import Foundation

/// What to tell the user when we hear nothing. macOS has no public way to ask about access to
/// sound, and without it we get the same silence as from an app that is simply quiet.
enum AccessNotice: Equatable {
    /// No sound has ever reached us, so access was most likely never given.
    case needed
    /// There was access before. The app may just be silent, so we only say what to check.
    case unheard(app: String)

    /// `unheard`: apps that have been playing for a few seconds without any sound for us.
    static func notice(isConfirmed: Bool, hadAccess: Bool, unheard: [String]) -> AccessNotice? {
        guard !isConfirmed, let app = unheard.first else { return nil }
        return hadAccess ? .unheard(app: app) : .needed
    }
}
