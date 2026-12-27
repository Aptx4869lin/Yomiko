import Foundation

/// The language of the menu and windows. It does not affect which languages can be read aloud.
enum InterfaceLanguage: String, CaseIterable {
    case zh, en, ja

    /// Set at launch and whenever the menu opens.
    static var current = system

    static var system: InterfaceLanguage { match(Locale.preferredLanguages) }

    /// The first preferred language the app has, otherwise English.
    static func match(_ preferred: [String]) -> InterfaceLanguage {
        preferred.lazy.compactMap { InterfaceLanguage(rawValue: String($0.prefix { $0 != "-" && $0 != "_" })) }.first ?? .en
    }

    var name: String { ["中文", "English", "日本語"][Self.allCases.firstIndex(of: self)!] }
}

/// Every interface text is written in all three languages where it is used.
func tr(_ zh: String, _ en: String, _ ja: String) -> String {
    switch InterfaceLanguage.current {
    case .zh: return zh
    case .en: return en
    case .ja: return ja
    }
}
