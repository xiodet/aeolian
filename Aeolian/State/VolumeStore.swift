import Foundation

struct AppVolume: Codable, Equatable {
    /// 0...1
    var level: Float = 1
    var isMuted = false
    /// Where the slider was before it was pulled down to zero.
    private(set) var levelBeforeZero: Float?

    init(level: Float = 1, isMuted: Bool = false) {
        self.level = level
        self.isMuted = isMuted
    }

    /// What the sound is multiplied by. Unmuting returns to the same level.
    var gain: Float { isMuted ? 0 : level }

    /// Where the slider stands: at zero while muted. Moving it up turns the sound on again.
    var slider: Float {
        get { gain }
        set {
            guard !isMuted || newValue > 0 else { return }
            // Anything shown as 0% is really zero.
            level = newValue < 0.005 ? 0 : newValue
            isMuted = false
        }
    }

    /// Muted, or turned down to zero. For the user it is the same.
    var isSilent: Bool { gain == 0 }

    /// When there is no earlier level to return to, the sound comes back quietly.
    static let quietLevel: Float = 0.25

    /// Call when the user takes the slider and when they let it go. On the way to zero the slider
    /// passes every small value, so the last one before zero would be useless.
    mutating func sliderHeld(_ isHeld: Bool) {
        if isHeld, level > 0 { levelBeforeZero = level }
        if !isHeld, level > 0 { levelBeforeZero = nil }
    }

    mutating func toggleSound() {
        if isSilent {
            isMuted = false
            if level == 0 { level = levelBeforeZero ?? Self.quietLevel }
            levelBeforeZero = nil
        } else {
            isMuted = true
        }
    }
}

/// Remembers volumes by bundle id between launches.
struct VolumeStore {
    private static let key = "appVolumes"
    private static let accessKey = "hadAudioAccess"
    private static let pinsKey = "pinnedApps"
    private static let outputsKey = "appOutputs"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> [String: AppVolume] {
        guard let data = defaults.data(forKey: Self.key) else { return [:] }
        return (try? JSONDecoder().decode([String: AppVolume].self, from: data)) ?? [:]
    }

    /// The sound of some app has reached us at least once. macOS has no public way to ask.
    var hadAccess: Bool {
        get { defaults.bool(forKey: Self.accessKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.accessKey) }
    }

    /// Bundle ids of the apps that are always in the list.
    /// Device UID by bundle id, for apps the user sent to a device of their own.
    var outputs: [String: String] {
        get { defaults.dictionary(forKey: Self.outputsKey) as? [String: String] ?? [:] }
        nonmutating set { defaults.set(newValue, forKey: Self.outputsKey) }
    }

    var pins: Set<String> {
        get { Set(defaults.stringArray(forKey: Self.pinsKey) ?? []) }
        nonmutating set { defaults.set(newValue.sorted(), forKey: Self.pinsKey) }
    }

    func save(_ volumes: [String: AppVolume]) {
        // Full volume is the default, so there is nothing to remember.
        let changed = volumes.filter { $0.value.gain != 1 }
        defaults.set(try? JSONEncoder().encode(changed), forKey: Self.key)
    }
}
