/// Decides what to do when the system output changes by itself.
///
/// macOS moves the sound back to AirPods in the ears as soon as something plays on another
/// device, above all during calls. It does not say who made a change, so we judge by the signs.
enum OutputChoice {
    enum Verdict {
        /// Play where the system plays.
        case follow
        /// Keep playing on the device the user has chosen.
        case hold
    }

    struct Change {
        /// The device we play on is still connected.
        var isOurDevicePresent = true
        /// The user picked it, as opposed to ending up on it when headphones went away.
        var isOurDeviceChosen = true
        /// Only wireless headphones pull the sound to themselves.
        var isToWireless = true
        var secondsSinceItConnected = Double.infinity
        var secondsSinceChoiceInAeolian = Double.infinity
        var secondsSinceClickOrKey = Double.infinity
    }

    static func verdict(on change: Change) -> Verdict {
        guard change.isOurDevicePresent, change.isOurDeviceChosen, change.isToWireless else { return .follow }
        // Headphones that have just connected are there to be used.
        guard change.secondsSinceItConnected > 10 else { return .follow }
        // macOS answers within a second. Nobody changes their mind in Control Center that fast.
        if change.secondsSinceChoiceInAeolian < 3 { return .hold }
        return isByUser(change) ? .follow : .hold
    }

    /// A choice in Control Center comes right after a click. Without one it was macOS itself.
    static func isByUser(_ change: Change) -> Bool {
        change.isOurDevicePresent && change.secondsSinceClickOrKey <= 0.7
    }
}
