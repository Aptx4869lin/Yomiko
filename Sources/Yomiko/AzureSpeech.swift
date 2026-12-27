import Foundation

struct CloudError: LocalizedError, Equatable {
    var message: String
    var errorDescription: String? { message }
}

struct CloudVoice: Codable, Equatable {
    var name: String, label: String, locale: String
    var gender: String?

    /// Reads several languages. The Turbo voices are left out because their price is not confirmed.
    var isMultilingual: Bool { name.hasSuffix("MultilingualNeural") && !name.contains("Turbo") }

    /// "晓晓 多语言 XiaoxiaoMultilingual" → "晓晓 Xiaoxiao", for the list that has only multilingual voices.
    var withoutMultilingual: CloudVoice {
        let id = name.dropFirst(locale.count + 1).dropLast("MultilingualNeural".count)
        let local = label.prefix { $0 != " " }
        let hasOwnName = local.unicodeScalars.contains { $0.properties.isIdeographic }
        var v = self
        v.label = hasOwnName ? "\(local) \(id)" : String(id)
        return v
    }

    var title: String {
        switch gender {
        case "Female": return tr("\(label)（女）", "\(label) (female)", "\(label)（女性）")
        case "Male": return tr("\(label)（男）", "\(label) (male)", "\(label)（男性）")
        default: return label
        }
    }
}

/// Azure AI Speech over its REST API.
struct AzureSpeech {
    static var regions: [(id: String, label: String)] { [
        ("japaneast", tr("日本东部（东京）", "Japan East (Tokyo)", "東日本（東京）")), ("japanwest", tr("日本西部（大阪）", "Japan West (Osaka)", "西日本（大阪）")), ("eastasia", tr("东亚（香港）", "East Asia (Hong Kong)", "東アジア（香港）")),
        ("southeastasia", tr("东南亚（新加坡）", "Southeast Asia (Singapore)", "東南アジア（シンガポール）")), ("koreacentral", tr("韩国中部（首尔）", "Korea Central (Seoul)", "韓国中部（ソウル）")), ("australiaeast", tr("澳大利亚东部", "Australia East", "オーストラリア東部")),
        ("eastus", tr("美国东部", "East US", "米国東部")), ("eastus2", tr("美国东部 2", "East US 2", "米国東部 2")), ("westus", tr("美国西部", "West US", "米国西部")), ("westus2", tr("美国西部 2", "West US 2", "米国西部 2")),
        ("westeurope", tr("西欧", "West Europe", "西ヨーロッパ")), ("northeurope", tr("北欧", "North Europe", "北ヨーロッパ")), ("uksouth", tr("英国南部", "UK South", "英国南部")),
    ] }
    static let locales: [Language: String] = [.chinese: "zh-CN", .english: "en-US", .japanese: "ja-JP"]
    static let defaultVoices: [Language: String] = [
        .chinese: "zh-CN-XiaoxiaoNeural", .english: "en-US-JennyNeural", .japanese: "ja-JP-NanamiNeural",
    ]
    /// Free characters per month on the F0 tier.
    static let freeCharacters = 500_000

    var key: String
    var region: String
    var session: URLSession = .shared
    var retryDelays: [TimeInterval] = [5, 10]

    /// Azure bills Chinese characters, including kanji, as two, and all markup inside <voice>.
    static func billableCharacters(_ chunk: CloudText.Chunk, speed: Double) -> Int {
        chunk.pieces.reduce(0) { sum, piece in
            let (open, close) = markup(piece, tagged: chunk.tagged, speed)
            return piece.text.unicodeScalars.reduce(sum + open.count + close.count) { $0 + ($1.properties.isIdeographic ? 2 : 1) }
        }
    }

    func synthesize(_ chunk: CloudText.Chunk, voice: String, speed: Double) async throws -> Data {
        var r = try request("cognitiveservices/v1")
        r.httpMethod = "POST"
        r.setValue("application/ssml+xml", forHTTPHeaderField: "Content-Type")
        r.setValue("audio-24khz-96kbitrate-mono-mp3", forHTTPHeaderField: "X-Microsoft-OutputFormat")
        r.httpBody = Data(Self.ssml(chunk, voice: voice, speed: speed).utf8)
        let data = try await send(r)
        guard !data.isEmpty else { throw CloudError(message: tr("Azure 没有返回声音，请换一个音色试试", "Azure returned no sound. Try another voice.", "Azure から音声が返ってきませんでした。別の声をお試しください")) }
        return data
    }

    /// Free of charge, so it also serves to check the key and region.
    func voices() async throws -> [CloudVoice] {
        struct Entry: Decodable { var ShortName, Locale, VoiceType: String; var LocalName: String?; var Gender: String? }
        let data = try await send(request("cognitiveservices/voices/list"))
        guard let entries = try? JSONDecoder().decode([Entry].self, from: data) else {
            throw CloudError(message: tr("看不懂 Azure 返回的音色列表", "Cannot read the voice list from Azure", "Azure の音声リストを読み取れません"))
        }
        let wanted = Set(Self.locales.values)
        // HD voices are billed at a different price, so they are left out.
        return entries.filter {
            wanted.contains($0.Locale) && $0.VoiceType == "Neural" && $0.ShortName.hasSuffix("Neural")
                && !$0.ShortName.contains("HD") && !$0.ShortName.contains(":")
        }.map {
            let id = $0.ShortName.dropFirst($0.Locale.count + 1).dropLast("Neural".count)
            let local = $0.LocalName ?? ""
            let name = local.isEmpty || local == id ? String(id) : "\(local) \(id)"
            return CloudVoice(name: $0.ShortName, label: name, locale: $0.Locale, gender: $0.Gender)
        }
    }

    /// Text for use inside XML, without the control characters that XML does not allow.
    static func escape(_ s: String) -> String {
        let valid = String(String.UnicodeScalarView(s.unicodeScalars.filter {
            $0.value >= 0x20 && $0.value != 0xFFFE && $0.value != 0xFFFF || $0 == "\n" || $0 == "\t"
        }))
        return valid.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "'", with: "&apos;")
    }

    static func ssml(_ chunk: CloudText.Chunk, voice: String, speed: Double) -> String {
        let body = chunk.pieces.map { piece in
            let (open, close) = markup(piece, tagged: chunk.tagged, speed)
            return open + escape(piece.text) + close
        }.joined()
        let locale = voice.split(separator: "-").prefix(2).joined(separator: "-")
        return "<speak version='1.0' xmlns='http://www.w3.org/2001/10/synthesis' xml:lang='\(escape(locale))'>"
            + "<voice name='\(escape(voice))'>\(body)</voice></speak>"
    }

    private static func markup(_ piece: CloudText.Piece, tagged: Bool, _ speed: Double) -> (String, String) {
        var (open, close) = abs(speed - 1) < 0.001 ? ("", "") : ("<prosody rate='\(speed)'>", "</prosody>")
        if tagged { (open, close) = ("<lang xml:lang='\(locales[piece.language]!)'>" + open, close + "</lang>") }
        return (open, close)
    }

    private func request(_ path: String) throws -> URLRequest {
        guard region.range(of: "^[a-z0-9]+$", options: .regularExpression) != nil,
              let url = URL(string: "https://\(region).tts.speech.microsoft.com/\(path)") else {
            throw CloudError(message: tr("区域不对，请重新选择", "The region is not valid. Choose it again.", "リージョンが正しくありません。選び直してください"))
        }
        var r = URLRequest(url: url, timeoutInterval: 30)
        r.setValue(key, forHTTPHeaderField: "Ocp-Apim-Subscription-Key")
        r.setValue("Yomiko", forHTTPHeaderField: "User-Agent")
        return r
    }

    private func send(_ r: URLRequest, attempt: Int = 0) async throws -> Data {
        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: r) } catch let e as URLError {
            switch e.code {
            case .cancelled: throw CancellationError()
            case .timedOut: throw CloudError(message: tr("Azure 响应超时，请再试一次", "Azure took too long to answer. Try again.", "Azure の応答がタイムアウトしました。もう一度お試しください"))
            default: throw CloudError(message: tr("连不上 Azure，请检查网络", "Cannot reach Azure. Check your internet connection.", "Azure に接続できません。ネットワークを確認してください"))
            }
        }
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200: return data
        case 401, 403: throw CloudError(message: tr("密钥不对，或者区域选错了", "The key or the region is wrong", "キーまたはリージョンが正しくありません"))
        case 429 where attempt < retryDelays.count:
            try await Task.sleep(nanoseconds: UInt64(retryDelays[attempt] * 1e9))
            return try await send(r, attempt: attempt + 1)
        case 429: throw CloudError(message: tr("请求太频繁，或者本月免费额度已用完", "Too many requests, or this month's free quota is used up", "リクエストが多すぎるか、今月の無料枠を使い切りました"))
        case 400: throw CloudError(message: tr("Azure 不接受这次请求，请换一个音色试试", "Azure rejected the request. Try another voice.", "Azure がリクエストを拒否しました。別の声をお試しください"))
        case let code: throw CloudError(message: tr("Azure 暂时出错（\(code)），请稍后再试", "Azure has a problem (\(code)). Try again later.", "Azure でエラーが発生しました（\(code)）。しばらくしてからお試しください"))
        }
    }
}
