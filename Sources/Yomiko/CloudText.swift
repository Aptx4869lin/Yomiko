import Foundation

enum Language: String, CaseIterable { case chinese, english, japanese }

/// Splits text into pieces for a cloud voice, each in one language.
enum CloudText {
    struct Piece: Equatable { var text: String; var language: Language }

    /// What one request reads: one language, or several when a single voice reads everything.
    struct Chunk: Equatable {
        var pieces: [Piece]
        /// Tell the voice the language of each piece. Needed only when the text mixes languages.
        var tagged = false
    }

    static func chunks(_ raw: String, oneVoice: Bool, first: Int = 120, rest: Int = 500) -> [Chunk] {
        let all = pieces(raw, first: first, rest: rest)
        guard oneVoice, Set(all.map(\.language)).count > 1 else { return all.map { Chunk(pieces: [$0]) } }
        var out: [Chunk] = []
        for p in all {
            let size = out.last?.pieces.reduce(p.text.count) { $0 + $1.text.count } ?? 0
            if !out.isEmpty, size <= (out.count == 1 ? first : rest) {
                out[out.count - 1].pieces.append(p)
            } else {
                out.append(Chunk(pieces: [p], tagged: true))
            }
        }
        return out
    }

    /// The first piece is short so that speech starts soon. Later ones are long, because the
    /// free Azure tier allows only 20 requests per minute.
    static func pieces(_ raw: String, first: Int = 120, rest: Int = 500) -> [Piece] {
        var text = raw.replacingOccurrences(of: "\r\n", with: "\n")
        for (pattern, with) in [(#"https?://\S+"#, " "), (#"[ \t\u00a0]+"#, " "), (#"(?<=[A-Za-z,;])\n(?=[a-z])"#, " ")] {
            text = text.replacingOccurrences(of: pattern, with: with, options: .regularExpression)
        }
        let parts = sentences(text).filter { $0.contains { $0.isLetter || $0.isNumber } }
        var out: [Piece] = []
        for (sentence, lang) in zip(parts, languages(of: parts)) {
            var remaining = Substring(sentence)
            while !remaining.isEmpty {
                let limit = out.count <= 1 ? first : rest
                if let last = out.last, last.language == lang, last.text.count + remaining.count <= limit {
                    out[out.count - 1].text += remaining
                    break
                }
                let room = out.isEmpty ? first : rest
                let cut = cutIndex(remaining, room)
                out.append(Piece(text: String(remaining[..<cut]), language: lang))
                remaining = remaining[cut...]
            }
        }
        return out.map { Piece(text: $0.text.trimmingCharacters(in: trimmed), language: $0.language) }
            .filter { !$0.text.isEmpty }
    }

    private static let trimmed = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "/|｜"))

    static func isKana(_ s: Unicode.Scalar) -> Bool { (0x3040...0x30FF).contains(s.value) && s.value != 0x30FB }

    /// Marks a sentence without kana as Chinese: words and punctuation that Japanese does not use that way.
    private static let chinese = Set("，我你您她它们們这這很也没沒吗嗎呢吧么麼是".unicodeScalars)
    private static let shiftJIS = String.Encoding(
        rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosJapanese.rawValue)))

    /// Kept in step with detect_languages in worker.py by Tests/language_cases.json.
    static func languages(of sentences: [String]) -> [Language] {
        enum Found { case sure(Language), han, short }
        let found: [Found] = sentences.map { s in
            let scalars = s.unicodeScalars
            let kana = scalars.filter(isKana).count, han = scalars.filter { $0.properties.isIdeographic }
            let chineseOnly = han.filter { !String($0).canBeConverted(to: shiftJIS) }.count  // mostly simplified characters
            if kana > 4 * chineseOnly { return .sure(.japanese) }
            if chineseOnly > 0 || (!han.isEmpty && scalars.contains(where: chinese.contains)) { return .sure(.chinese) }
            if !han.isEmpty { return .han }
            let words = s.split { !($0.isLetter || $0.isNumber || "'’-_".contains($0)) }.filter { $0.first!.isLetter }
            return s.count >= 40 || words.count >= 3 ? .sure(.english) : .short
        }
        // Kanji-only lines and short fragments follow the text around them.
        let anyHan = found.contains { if case .han = $0 { return true } else { return false } }
        var out: [Language] = []
        for (i, f) in found.enumerated() {
            let later = found[(i + 1)...].compactMap { f -> Language? in if case .sure(let l) = f { return l } else { return nil } }
            let near = out.reversed() + later
            switch f {
            case .sure(let l): out.append(l)
            case .han: out.append(near.first { $0 != .english } ?? .chinese)
            case .short: out.append(near.first ?? (anyHan ? .chinese : .english))
            }
        }
        return out
    }

    private static func sentences(_ text: String) -> [String] {
        var out: [String] = [], current = ""
        let chars = Array(text)
        for (i, c) in chars.enumerated() {
            current.append(c)
            let next = i + 1 < chars.count ? chars[i + 1] : "\n"
            // "Title / 題名 / Title": parts of a line that may be in different languages.
            let slash = c == "｜" || ("/|".contains(c) && next == " " && i >= 2 && chars[i - 1] == " " && i + 2 < chars.count
                && !chars[i - 2].isNumber && !chars[i + 2].isNumber)
            if "。！？!?；;…\n".contains(c) || (c == "." && next.isWhitespace) || slash {
                out.append(current)
                current = ""
            }
        }
        if !current.isEmpty { out.append(current) }
        return out
    }

    private static func cutIndex(_ s: Substring, _ limit: Int) -> Substring.Index {
        guard let end = s.index(s.startIndex, offsetBy: limit, limitedBy: s.endIndex), end < s.endIndex else { return s.endIndex }
        let head = s[..<end]
        for marks in ["，、：,:", " "] {
            if let i = head.lastIndex(where: { marks.contains($0) }), s.distance(from: s.startIndex, to: i) > limit / 4 {
                return s.index(after: i)
            }
        }
        return end
    }
}
