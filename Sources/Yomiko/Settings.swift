import Foundation

/// User settings, shared with the Python backend through settings.json.
struct Settings {
    var raw: [String: Any]
    init() {
        raw = (try? JSONSerialization.jsonObject(with: Data(contentsOf: Paths.settings))) as? [String: Any] ?? [:]
    }
    mutating func set(_ key: String, _ value: Any) {
        raw[key] = value
        if let d = try? JSONSerialization.data(withJSONObject: raw, options: [.prettyPrinted, .sortedKeys]) {
            try? d.write(to: Paths.settings, options: .atomic)
        }
    }
    var interfaceLanguage: InterfaceLanguage {
        (raw["language"] as? String).flatMap(InterfaceLanguage.init) ?? .system
    }
    var hotKey: HotKey {
        guard let h = raw["hotKey"] as? [String: Any], let c = h["code"] as? Int, let m = h["modifiers"] as? Int,
              let n = h["name"] as? String else { return .standard }
        return HotKey(code: UInt32(c), mods: UInt32(m), name: n)
    }
}
