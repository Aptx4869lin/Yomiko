import Carbon.HIToolbox

/// A global shortcut, stored with Carbon key and modifier codes.
struct HotKey {
    var code: UInt32, mods: UInt32, name: String
    static let standard = HotKey(code: UInt32(kVK_ANSI_X), mods: UInt32(controlKey | optionKey), name: "⌃⌥X")
    var json: [String: Any] { ["code": Int(code), "modifiers": Int(mods), "name": name] }
}
