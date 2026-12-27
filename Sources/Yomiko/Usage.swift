import Foundation

/// Characters sent to a cloud service this calendar month (UTC), counted locally.
final class Usage {
    struct Entry: Codable, Equatable { var month: String; var used: Int; var allowOver = false }
    static let warnAt = 0.8, stopAt = 0.95

    private let url: URL
    private let now: () -> Date
    private var entries: [String: Entry]

    init(url: URL, now: @escaping () -> Date = Date.init) {
        self.url = url
        self.now = now
        entries = (try? JSONDecoder().decode([String: Entry].self, from: Data(contentsOf: url))) ?? [:]
    }

    private var month: String {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        let d = c.dateComponents([.year, .month], from: now())
        return String(format: "%04d-%02d", d.year!, d.month!)
    }

    subscript(service: String) -> Entry {
        get { entries[service].flatMap { $0.month == month ? $0 : nil } ?? Entry(month: month, used: 0) }
        set {
            entries[service] = newValue
            if let d = try? JSONEncoder().encode(entries) { try? d.write(to: url, options: .atomic) }
        }
    }

    func add(_ n: Int, to service: String) { self[service].used = max(0, self[service].used + n) }

    func wouldExceed(_ n: Int, service: String, limit: Int) -> Bool {
        let e = self[service]
        return limit > 0 && !e.allowOver && Double(e.used + n) > Double(limit) * Self.stopAt
    }

    /// 82000 → "8.2 万" in Chinese, "82K" in English
    static func short(_ n: Int) -> String {
        guard n >= 10_000 else { return "\(n)" }
        let (unit, suffix): (Double, String)
        switch InterfaceLanguage.current {
        case .zh: (unit, suffix) = (10_000, " 万")
        case .ja: (unit, suffix) = (10_000, "万")
        case .en: (unit, suffix) = n < 1_000_000 ? (1_000, "K") : (1_000_000, "M")
        }
        let s = String(format: "%.1f", Double(n) / unit)
        return (s.hasSuffix(".0") ? String(s.dropLast(2)) : s) + suffix
    }
}
