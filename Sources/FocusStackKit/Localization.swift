import Foundation

/// The languages of the interface. English is the default.
public enum Language: String, CaseIterable, Sendable {
    case english = "en"
    case spanish = "es"

    /// The supported language that macOS would choose for `preferences`:
    /// the first one in that list that is supported, or else English.
    public static func preferred(from preferences: [String] = Locale.preferredLanguages) -> Language {
        // `allCases` starts with English, which is what an unmatched list gets.
        let match = Bundle.preferredLocalizations(from: allCases.map(\.rawValue), forPreferences: preferences).first
        return match.flatMap(Language.init(rawValue:)) ?? .english
    }

    /// The language of this run.
    public static let current = preferred()
}

/// The text for the current language. Messages are written as pairs, next to
/// where they are used, so that none can lack a translation.
public func localized(_ english: String, _ spanish: String) -> String {
    Language.current == .spanish ? spanish : english
}
