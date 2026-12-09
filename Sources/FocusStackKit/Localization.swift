import Foundation
import os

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

    private static let selection = OSAllocatedUnfairLock(initialState: preferred())

    /// The language of the texts. It starts as the preferred one and can be
    /// changed while running.
    public static var current: Language {
        get { selection.withLock { $0 } }
        set { selection.withLock { $0 = newValue } }
    }
}

/// The text for the current language. Messages are written as pairs, next to
/// where they are used, so that none can lack a translation.
public func localized(_ english: String, _ spanish: String) -> String {
    Language.current == .spanish ? spanish : english
}
