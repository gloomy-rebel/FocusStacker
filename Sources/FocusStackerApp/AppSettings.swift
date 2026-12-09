import FocusStackKit
import Foundation
import Observation

/// What the Settings window changes, kept in the user defaults.
@MainActor @Observable
final class AppSettings {
    private static let animationKey = "animation"
    private static let sortKey = "sortByFocus"
    private static let photoKey = "copyPhotoInformation"
    private static let locationKey = "copyLocation"
    private static let formatKey = "saveFormat"
    private static let qualityKey = "saveQuality"
    /// The standard per-app language override of macOS. System Settings writes
    /// the same key, and AppKit reads it to draw its menus and dialogs.
    private static let languagesKey = "AppleLanguages"

    /// `nil` follows the system.
    var language: Language? {
        didSet { applyLanguage() }
    }

    /// What is shown next to each photo while processing.
    var animation: PreviewStyle {
        didSet { UserDefaults.standard.set(animation.rawValue, forKey: Self.animationKey) }
    }

    /// Whether to find the focus order instead of trusting the file names.
    var sortByFocus: Bool {
        didSet { UserDefaults.standard.set(sortByFocus, forKey: Self.sortKey) }
    }

    /// Whether the saved result carries the camera, lens, exposure and date of the photos.
    var copyPhotoInformation: Bool {
        didSet { UserDefaults.standard.set(copyPhotoInformation, forKey: Self.photoKey) }
    }

    /// Whether the saved result carries the location of the photos.
    var copyLocation: Bool {
        didSet { UserDefaults.standard.set(copyLocation, forKey: Self.locationKey) }
    }

    var metadata: MetadataOptions {
        MetadataOptions(photo: copyPhotoInformation, location: copyLocation)
    }

    /// The format and quality last used to save.
    var saveFormat: OutputFormat {
        didSet { UserDefaults.standard.set(saveFormat.rawValue, forKey: Self.formatKey) }
    }

    var saveQuality: Double {
        didSet { UserDefaults.standard.set(saveQuality, forKey: Self.qualityKey) }
    }

    /// The language macOS draws its own menus and dialogs in until a restart.
    let launchLanguage = Language.current

    init() {
        sortByFocus = UserDefaults.standard.bool(forKey: Self.sortKey)
        copyPhotoInformation = UserDefaults.standard.bool(forKey: Self.photoKey)
        copyLocation = UserDefaults.standard.bool(forKey: Self.locationKey)
        saveFormat = UserDefaults.standard.string(forKey: Self.formatKey)
            .flatMap(OutputFormat.init(rawValue:)).flatMap { OutputFormat.available.contains($0) ? $0 : nil }
            ?? .png
        let quality = UserDefaults.standard.double(forKey: Self.qualityKey)
        saveQuality = quality > 0 ? min(quality, 1) : ImageFile.defaultQuality
        animation = UserDefaults.standard.string(forKey: Self.animationKey)
            .flatMap(PreviewStyle.init(rawValue:)) ?? .composite
        let own = Self.defaults(of: Bundle.main.bundleIdentifier)?[Self.languagesKey] as? [String]
        // The storage, so that loading the choice does not apply it again.
        _language = own.map { Language.preferred(from: $0) }
    }

    private func applyLanguage() {
        if let language {
            UserDefaults.standard.set([language.rawValue], forKey: Self.languagesKey)
            Language.current = language
        } else {
            UserDefaults.standard.removeObject(forKey: Self.languagesKey)
            let system = Self.defaults(of: UserDefaults.globalDomain)?[Self.languagesKey] as? [String]
            Language.current = Language.preferred(from: system ?? [])
        }
    }

    /// The values stored in one domain only, without the ones it inherits.
    private static func defaults(of domain: String?) -> [String: Any]? {
        domain.flatMap { UserDefaults.standard.persistentDomain(forName: $0) }
    }
}
