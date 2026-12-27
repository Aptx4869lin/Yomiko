import Foundation

/// The Speechify API. Only Simba 3.5 reads Chinese and Japanese.
struct SpeechifySpeech {
    static let model = "simba-3.5"
    static let freeCharacters = 333_000
    static let defaultVoices: [Language: String] = [.chinese: "tinglan", .english: "harper_32", .japanese: "tsumugi"]
    /// 0.1 s of sound.
    static let pieceSize = 4800

    var key: String
    var session: URLSession = .shared
    var retryDelays: [TimeInterval] = [2, 5]

    /// Every character counts as one, including Chinese characters. Markup is free.
    static func billableCharacters(_ chunk: CloudText.Chunk) -> Int {
        chunk.pieces.reduce(0) { $0 + $1.text.unicodeScalars.count }
    }

    /// Returns as soon as the service answers; the sound arrives while it plays.
    func synthesize(_ chunk: CloudText.Chunk, voice: String, speed: Double) async throws -> CloudAudio {
        var r = request("audio/stream")
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // No "language": the voice's own one applies, which is what Speechify advises for text with foreign words in it.
        r.httpBody = try JSONSerialization.data(withJSONObject: [
            "input": Self.ssml(chunk, speed: speed), "voice_id": voice, "model": Self.model, "output_format": "pcm_24000",
        ])
        let bytes = try await send(r)
        return .samples(AsyncThrowingStream { out in
            let task = Task {
                do {
                    var piece = Data()
                    for try await byte in bytes {
                        piece.append(byte)
                        if piece.count == Self.pieceSize { out.yield(piece); piece = Data() }
                    }
                    if piece.count > 1 { out.yield(piece.prefix(piece.count / 2 * 2)) }
                    out.finish()
                } catch { out.finish(throwing: Self.explain(error)) }
            }
            out.onTermination = { _ in task.cancel() }
        })
    }

    /// Reads no text aloud, so it also serves to check the key. Offers the voices that Speechify recommends and the user's own.
    func voices() async throws -> [CloudVoice] {
        struct Entry: Decodable { var id, display_name, locale, type: String; var gender: String?; var staff_pick_rank: Int? }
        struct Page: Decodable { var voices: [Entry]; var next_cursor: String? }
        var out: [CloudVoice] = []
        for language in Language.allCases {
            var found: [Entry] = [], cursor: String?
            repeat {
                var query = [URLQueryItem(name: "locale", value: AzureSpeech.locales[language]!),
                             URLQueryItem(name: "model", value: Self.model), URLQueryItem(name: "limit", value: "200")]
                if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
                var data = Data()
                do { for try await byte in try await send(request("voices", query)) { data.append(byte) } } catch { throw Self.explain(error) }
                guard let page = try? JSONDecoder().decode(Page.self, from: data) else {
                    throw CloudError(message: tr("看不懂 Speechify 返回的音色列表", "Cannot read the voice list from Speechify", "Speechify の音声リストを読み取れません"))
                }
                found += page.voices
                cursor = page.next_cursor == cursor ? nil : page.next_cursor
            } while cursor != nil
            let picks = found.filter { $0.staff_pick_rank != nil }.sorted { $0.staff_pick_rank! < $1.staff_pick_rank! }
            let own = found.filter { $0.type == "personal" && $0.staff_pick_rank == nil }
            out += (picks.isEmpty ? found : picks + own).map {
                CloudVoice(name: $0.id, label: $0.display_name, locale: AzureSpeech.locales[language]!, gender: $0.gender?.capitalized)
            }
        }
        return out
    }

    static func ssml(_ chunk: CloudText.Chunk, speed: Double) -> String {
        let text = AzureSpeech.escape(chunk.pieces.map(\.text).joined(separator: " "))
        let change = Int((speed * 100).rounded()) - 100
        return change == 0 ? "<speak>\(text)</speak>"
            : "<speak><prosody rate=\"\(change > 0 ? "+" : "")\(change)%\">\(text)</prosody></speak>"
    }

    private func request(_ path: String, _ query: [URLQueryItem] = []) -> URLRequest {
        var url = URLComponents(string: "https://api.speechify.ai/v1/\(path)")!
        if !query.isEmpty { url.queryItems = query }
        var r = URLRequest(url: url.url!, timeoutInterval: 30)
        r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        r.setValue("Yomiko", forHTTPHeaderField: "User-Agent")
        return r
    }

    private static func explain(_ error: Error) -> Error {
        guard let e = error as? URLError else { return error }
        switch e.code {
        case .cancelled: return CancellationError()
        case .timedOut: return CloudError(message: tr("Speechify 响应超时，请再试一次", "Speechify took too long to answer. Try again.", "Speechify の応答がタイムアウトしました。もう一度お試しください"))
        default: return CloudError(message: tr("连不上 Speechify，请检查网络", "Cannot reach Speechify. Check your internet connection.", "Speechify に接続できません。ネットワークを確認してください"))
        }
    }

    private func send(_ r: URLRequest, attempt: Int = 0) async throws -> URLSession.AsyncBytes {
        let bytes: URLSession.AsyncBytes, response: URLResponse
        do { (bytes, response) = try await session.bytes(for: r) } catch { throw Self.explain(error) }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 200 { return bytes }
        bytes.task.cancel()
        switch code {
        case 401, 403: throw CloudError(message: tr("Speechify 密钥不对，或者没有权限", "The Speechify key is wrong or lacks permission", "Speechify のキーが正しくないか、権限がありません"))
        case 402: throw CloudError(message: tr("Speechify 的额度已用完", "Your Speechify quota is used up", "Speechify の利用枠を使い切りました"))
        case 429 where attempt < retryDelays.count:
            try await Task.sleep(nanoseconds: UInt64(retryDelays[attempt] * 1e9))
            return try await send(r, attempt: attempt + 1)
        case 429: throw CloudError(message: tr("请求太频繁，请稍后再试", "Too many requests. Try again later.", "リクエストが多すぎます。しばらくしてからお試しください"))
        case 400, 404: throw CloudError(message: tr("Speechify 不接受这次请求，请换一个音色或换段文字试试", "Speechify rejected the request. Try another voice or text.", "Speechify がリクエストを拒否しました。別の声かテキストをお試しください"))
        default: throw CloudError(message: tr("Speechify 暂时出错（\(code)），请稍后再试", "Speechify has a problem (\(code)). Try again later.", "Speechify でエラーが発生しました（\(code)）。しばらくしてからお試しください"))
        }
    }
}
