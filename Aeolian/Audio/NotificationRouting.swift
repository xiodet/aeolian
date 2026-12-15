/// Where macOS plays notification and alert sounds. Pure logic, so it can be tested.
enum NotificationRouting {
    /// `chosenUID` nil means "same as sound output". A chosen device that is gone gives way to the
    /// sound output until it comes back.
    static func target(chosenUID: String?, present: [(id: UInt32, uid: String)], mainOutput: UInt32?) -> UInt32? {
        if let chosenUID, let chosen = present.first(where: { $0.uid == chosenUID }) { return chosen.id }
        return mainOutput
    }

    /// Alert volume of macOS, 0...100, after the mute button. Coming back from zero with no earlier
    /// level, sounds return quietly.
    static func afterMuteButton(current: Int, before: Int?) -> Int {
        guard current == 0 else { return 0 }
        return before.flatMap { $0 > 0 ? $0 : nil } ?? 25
    }
}
