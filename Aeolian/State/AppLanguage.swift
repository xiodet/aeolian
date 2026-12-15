import Foundation

/// The language of our windows. It changes at once, without a restart.
enum AppLanguage: String, CaseIterable {
    case system
    case english = "en"
    case ukrainian = "uk"
    case russian = "ru"

    static let key = "language"

    static var current: AppLanguage {
        UserDefaults.standard.string(forKey: key).flatMap(AppLanguage.init) ?? .system
    }

    /// SwiftUI looks up the texts of a window by its locale.
    var locale: Locale {
        self == .system ? .current : Locale(identifier: rawValue)
    }

    /// For texts outside of windows: the folder with the translations into this language.
    var bundle: Bundle {
        guard self != .system, let path = Bundle.main.path(forResource: rawValue, ofType: "lproj") else { return .main }
        return Bundle(path: path) ?? .main
    }

    /// Everyone must be able to find their own language, so these are never translated.
    var ownName: String {
        switch self {
        case .system: ""
        case .english: "English"
        case .ukrainian: "Українська"
        case .russian: "Русский"
        }
    }
}
