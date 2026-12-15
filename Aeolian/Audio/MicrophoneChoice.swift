/// What to do when the system microphone changes. Pure logic, so it can be tested.
///
/// Headphones switch to a low-quality call mode as soon as an app uses their microphone. When the
/// user has chosen another microphone in Aeolian, the choice holds when headphones connect.
enum MicrophoneChoice {
    enum Verdict: Equatable {
        /// Nothing to do.
        case keep
        /// macOS took the newly connected headphones by itself: give back the chosen microphone.
        case restoreChosen
        /// The user chose another microphone elsewhere, for example in Control Center.
        case adoptAsChoice
    }

    /// macOS picks the headphones' microphone by itself within this time after they connect.
    /// Later changes are the user's own.
    static let connectSeconds = 10.0

    /// `isStarting`: Aeolian has just launched, and macOS may have changed the microphone meanwhile,
    /// for example when headphones connected during login.
    static func verdict(
        hasChoice: Bool,
        isChosenCurrent: Bool,
        isChosenPresent: Bool,
        secondsSinceCurrentConnected: Double?,
        secondsSinceChosenConnected: Double?,
        isStarting: Bool = false
    ) -> Verdict {
        guard hasChoice, !isChosenCurrent else { return .keep }
        // For example the lid is closed and the Mac's microphone is gone. It comes back later.
        guard isChosenPresent else { return .keep }
        let isRecent = { (seconds: Double?) in seconds.map { $0 < connectSeconds } ?? false }
        if isStarting || isRecent(secondsSinceCurrentConnected) || isRecent(secondsSinceChosenConnected) {
            return .restoreChosen
        }
        return .adoptAsChoice
    }
}
