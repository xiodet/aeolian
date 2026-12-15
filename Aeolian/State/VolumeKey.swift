import Foundation

/// One press or release of a volume key, and what it means. No system calls here, so it can be tested.
struct VolumeKey: Equatable {
    enum Kind: Int {
        // The numbers macOS gives these keys (NX_KEYTYPE_… in ev_keymap.h).
        case up = 0, down = 1, mute = 7
    }

    struct Modifiers: OptionSet {
        let rawValue: Int
        static let shift = Modifiers(rawValue: 1)
        static let option = Modifiers(rawValue: 2)
        static let commandOrControl = Modifiers(rawValue: 4)
    }

    let kind: Kind
    let isPressed: Bool
    /// The key is being held, and macOS repeats the press.
    let isRepeat: Bool
    var modifiers: Modifiers = []

    /// macOS packs the key, its state and the repeat mark into one number. `nil` for other keys,
    /// such as brightness or play.
    init?(data: Int, modifiers: Modifiers = []) {
        guard let kind = Kind(rawValue: (data >> 16) & 0xFFFF) else { return nil }
        let state = (data >> 8) & 0xFF
        guard state == 0xA || state == 0xB else { return nil }
        self.kind = kind
        isPressed = state == 0xA
        isRepeat = data & 1 == 1
        self.modifiers = modifiers
    }

    /// We take a key only when macOS would change the wrong device.
    /// Option alone opens the sound settings, so that and other shortcuts stay with macOS.
    func isOurs(isSystemElsewhere: Bool, canSetVolume: Bool) -> Bool {
        isSystemElsewhere && canSetVolume && (modifiers.isSubset(of: .shift) || modifiers == [.shift, .option])
    }

    /// Like macOS: 16 steps from silence to full, or 64 with Option and Shift.
    /// Goes to the nearest mark in that direction, so the steps stay even after using the slider.
    func volume(after volume: Float) -> Float {
        let steps: Float = modifiers == [.shift, .option] ? 64 : 16
        let position = volume * steps
        // Devices round the volume a little. Without this allowance a press could change nothing.
        let allowance: Float = 0.1
        let next = switch kind {
        case .up: (position + allowance).rounded(.down) + 1
        case .down: (position - allowance).rounded(.up) - 1
        case .mute: position
        }
        return min(max(next / steps, 0), 1)
    }
}
