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

    /// "2M", "500K", "2,000,000" or "200万" → characters; empty → 0, which means no limit; nil if it is not a number.
    static func parse(_ typed: String) -> Int? {
        var s = (typed.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? typed).uppercased()
        s.removeAll { $0.isWhitespace || $0 == "," }
        if s.isEmpty { return 0 }
        var unit = 1.0
        if let u = ["K": 1e3, "M": 1e6, "B": 1e9, "万": 1e4, "萬": 1e4][String(s.last!)] { unit = u; s.removeLast() }
        guard s.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }), let n = Double(s), n * unit <= 1e12 else { return nil }
        return Int((n * unit).rounded())
    }

    /// 950 → "950", 82000 → "82K", 1500000 → "1.5M"
    static func short(_ n: Int) -> String {
        for (unit, suffix) in [(1_000_000_000, "B"), (1_000_000, "M"), (1_000, "K")] {
            // Compare the rounded value, so that 999,999 is "1M" and not "1000K".
            let tenths = (Double(n) / Double(unit) * 10).rounded()
            if n >= 1_000, tenths >= 10 { return String(format: "%g", tenths / 10) + suffix }
        }
        return "\(n)"
    }
}
