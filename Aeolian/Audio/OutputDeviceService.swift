import AudioToolbox
import CoreAudio
import CoreGraphics
import Foundation
import Observation
import os

/// The Mac's output devices, the one we play on and its volume. Changes the real system settings,
/// so the volume keys and Control Center show the same.
@MainActor
@Observable
final class OutputDeviceService {
    struct Device: Identifiable, Equatable {
        let id: AudioObjectID
        let uid: String
        let name: String
        let symbol: String
    }

    private(set) var devices: [Device] = []
    var currentDevice: Device? { devices.first { $0.id == currentID } }
    /// The device we play on: the user's last choice. Normally also the system default.
    private(set) var currentID: AudioObjectID?
    /// macOS has moved its own output elsewhere, and we stay.
    private(set) var isHoldingOutput = false {
        didSet { if isHoldingOutput != oldValue { onHoldingChange() } }
    }
    /// The user has just left wireless headphones, and macOS may return its output to them any moment.
    private var isSettling = false {
        didSet { if isSettling != oldValue { onHoldingChange() } }
    }
    /// macOS would show or change the volume of another device.
    var isSystemElsewhere: Bool { isHoldingOutput || isSettling }
    /// `nil` when the device has no volume control of its own, like many HDMI displays.
    private(set) var volume: Float?
    private(set) var isMuted: Bool?

    /// The user has chosen a device here.
    @ObservationIgnored var onChoice: (AudioObjectID, TapEngine.Transition) -> Void = { _, _ in }
    /// The system output has changed, and we follow it.
    @ObservationIgnored var onFollow: (AudioObjectID?) -> Void = { _ in }
    /// The system output has changed, and we stay where we are.
    @ObservationIgnored var onHold: () -> Void = {}
    /// The system output and ours have parted or met again.
    @ObservationIgnored var onHoldingChange: () -> Void = {}

    @ObservationIgnored private var volumeBeforeZero: Float?
    @ObservationIgnored private var systemID: AudioObjectID?
    @ObservationIgnored private var isCurrentChosen = false
    /// Whether macOS returns its output to the wireless headphones after we choose another device.
    /// Depends on the headphones' settings, so it is learned anew whenever some device connects.
    @ObservationIgnored private var pullsBack: Bool?
    @ObservationIgnored private var chosenAt: ContinuousClock.Instant?
    /// By UID: the same AirPods may come back under a new number in the middle of a call.
    @ObservationIgnored private var presence: [String: (connectedAt: ContinuousClock.Instant?, seenAt: ContinuousClock.Instant)] = [:]
    @ObservationIgnored private var wasPresent: Set<String> = []
    @ObservationIgnored private var systemListeners: [PropertyListener] = []
    @ObservationIgnored private var volumeListeners: [PropertyListener] = []
    @ObservationIgnored private var jackListeners: [AudioObjectID: PropertyListener] = [:]
    @ObservationIgnored private var ownChange = ContinuousClock.now - .seconds(1)
    @ObservationIgnored private var delayedRefresh: Task<Void, Never>?

    func start() {
        systemListeners = [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice].compactMap {
            listen(.system, $0, scope: kAudioObjectPropertyScopeGlobal) { [weak self] in self?.reload() }
        }
        reload()
    }

    func select(_ device: Device) {
        guard device.id != currentID else { return }
        chosenAt = .now
        isCurrentChosen = true
        play(on: device.id)

        let leavesWireless = systemID.map(Self.isWireless) == true && !Self.isWireless(device.id)
        if leavesWireless, pullsBack != false { settle() }
        if systemID == device.id {
            onChoice(device.id, .crossfade)
        } else if leavesWireless, pullsBack == true {
            // macOS would return its output to the headphones at once, and each change interrupts
            // every app. The result is the same without touching it, only without the pause.
            isHoldingOutput = true
            onChoice(device.id, .crossfade)
        } else {
            let change = { [weak self] in
                guard let self else { return }
                attempt("select output") {
                    try AudioObjectID.system.write(kAudioHardwarePropertyDefaultOutputDevice, device.id)
                }
                if leavesWireless { learnIfLeftAlone(device.id) }
            }
            onChoice(device.id, .changeSystem(change, mayBePulledBack: leavesWireless && pullsBack == nil))
        }
    }

    private func settle() {
        isSettling = true
        let choice = chosenAt
        Task {
            try? await Task.sleep(for: .seconds(3))
            if chosenAt == choice { isSettling = false }
        }
    }

    /// macOS had a few seconds to pull its output back and did not.
    private func learnIfLeftAlone(_ id: AudioObjectID) {
        Task {
            try? await Task.sleep(for: .seconds(3))
            // While nothing plays, macOS has no reason to do it, so that proves nothing.
            let isPlaying = try? id.read(kAudioDevicePropertyDeviceIsRunningSomewhere, initial: UInt32(0))
            if systemID == id, currentID == id, isPlaying == 1 { pullsBack = false }
        }
    }

    private func setVolume(_ newVolume: Float) {
        guard let currentID, volume != nil else { return }
        volume = newVolume
        ownChange = .now
        attempt("set volume") {
            try currentID.write(Self.volumeSelector, scope: Self.output, newVolume)
        }
    }

    /// The slider stands at zero while muted. Moving it up turns the sound on again.
    func moveSlider(to newVolume: Float) {
        guard isMuted == true else {
            setVolume(newVolume)
            // Zero is not silence: the built-in speakers still play at -63.5 dB. macOS mutes them too.
            if newVolume == 0 { setMuted(true) }
            return
        }
        guard newVolume > 0 else { return }
        // First the volume: otherwise the old, maybe loud one would be heard for a moment.
        setVolume(newVolume)
        setMuted(false)
    }

    /// Muted, or turned down to zero. For the user it is the same.
    var isSilent: Bool { isMuted == true || volume == 0 }

    /// The same as in `AppVolume`: remembers where the slider was before it went down to zero.
    func sliderHeld(_ isHeld: Bool) {
        guard let volume, volume > 0 else { return }
        volumeBeforeZero = isHeld ? volume : nil
    }

    func toggleSound() {
        guard isSilent else { return setMuted(true) }
        // With no earlier level to return to, the sound comes back quietly.
        if volume == 0 { setVolume(volumeBeforeZero ?? AppVolume.quietLevel) }
        setMuted(false)
    }

    private func setMuted(_ muted: Bool) {
        guard let currentID, isMuted != nil else { return }
        // Shown at once: the check below may come half a second later. It corrects us after a failure.
        isMuted = muted
        attempt("set mute") {
            try currentID.write(kAudioDevicePropertyMute, scope: Self.output, UInt32(muted ? 1 : 0))
        }
        refreshVolume()
    }

    // MARK: Reading

    private static let output = kAudioObjectPropertyScopeOutput
    /// One slider for the whole device, even if it has a separate volume for each channel.
    private static let volumeSelector = kAudioHardwareServiceDeviceProperty_VirtualMainVolume

    /// Devices come and go while the Mac sleeps, and not every change is announced.
    func refreshAfterSleep() {
        reload()
    }

    private func reload() {
        let ids = (try? AudioObjectID.system.readObjectIDs(kAudioHardwarePropertyDevices)) ?? []
        let newDevices = ids.filter(isSelectable).map(describe)
        if newDevices != devices { devices = newDevices }
        listenToJacks()

        notePresence(of: ids)
        // For a moment after headphones go away, macOS may have no output at all and reports 0.
        let newID = (try? AudioObjectID.system.read(
            kAudioHardwarePropertyDefaultOutputDevice, initial: AudioObjectID.unknown))
            .flatMap { $0 == .unknown ? nil : $0 }
        let isOurDevicePresent = currentID.map(ids.contains) ?? false
        if newID != systemID || !isOurDevicePresent {
            let isFirst = currentID == nil
            systemID = newID
            systemOutputChanged(to: newID, isOurDevicePresent: isOurDevicePresent, isFirst: isFirst)
        }
        refreshVolume()
    }

    private func systemOutputChanged(to newID: AudioObjectID?, isOurDevicePresent: Bool, isFirst: Bool) {
        guard newID != currentID else {
            // The system has come back to our device, and apps reopen their sound once more.
            if isHoldingOutput { onHold() }
            isHoldingOutput = false
            return
        }
        let now = ContinuousClock.now
        var change = OutputChoice.Change(isOurDevicePresent: isOurDevicePresent, isOurDeviceChosen: isCurrentChosen)
        if let newID {
            change.isToWireless = Self.isWireless(newID)
            if let connectedAt = uid(of: newID).flatMap({ presence[$0]?.connectedAt }) {
                change.secondsSinceItConnected = (now - connectedAt) / .seconds(1)
            }
        }
        if let chosenAt { change.secondsSinceChoiceInAeolian = (now - chosenAt) / .seconds(1) }
        change.secondsSinceClickOrKey = [CGEventType.leftMouseDown, .keyDown]
            .map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }
            .min() ?? .infinity

        let verdict = OutputChoice.verdict(on: change)
        Logger.audio.notice("""
            System output changed: device=\(newID ?? 0) ours=\(self.currentID ?? 0) \
            verdict=\(String(describing: verdict), privacy: .public) \(String(describing: change), privacy: .public)
            """)
        switch verdict {
        case .hold:
            if change.secondsSinceChoiceInAeolian < 3 { pullsBack = true }
            isHoldingOutput = true
            onHold()
        case .follow:
            isCurrentChosen = !isFirst && OutputChoice.isByUser(change)
            play(on: newID)
            if !isFirst { onFollow(newID) }
        }
    }

    private func play(on id: AudioObjectID?) {
        isHoldingOutput = false
        isSettling = false
        guard id != currentID else { return }
        currentID = id
        volumeBeforeZero = nil
        // A recent change was about the previous device, so there is nothing to wait for.
        ownChange = .now - .seconds(1)
        listenToVolume()
        refreshVolume()
        // It may have been left at zero but not muted.
        if volume == 0, isMuted == false { setMuted(true) }
    }

    /// Remembers when each device appeared. A gap of a few seconds is not a new connection.
    private func notePresence(of ids: [AudioObjectID]) {
        let now = ContinuousClock.now
        let isFirst = presence.isEmpty
        // We create helper devices all the time. They are not new headphones.
        let uids = ids.compactMap(uid).filter { !Self.isOurs($0) }
        for uid in uids {
            let known = presence[uid]
            let isNew = known.map { !wasPresent.contains(uid) && now - $0.seenAt > .seconds(3) } ?? true
            if isNew, !isFirst { pullsBack = nil }
            presence[uid] = (isFirst ? nil : isNew ? now : known?.connectedAt, now)
        }
        // Devices that have just gone were present until now.
        for uid in wasPresent { presence[uid]?.seenAt = now }
        wasPresent = Set(uids)
    }

    private static func isOurs(_ uid: String) -> Bool {
        uid.hasPrefix("io.github.xiodet.aeolian.")
    }

    private func uid(of id: AudioObjectID) -> String? {
        try? id.readString(kAudioDevicePropertyDeviceUID)
    }

    private static func isWireless(_ id: AudioObjectID) -> Bool {
        let transport = try? id.read(kAudioDevicePropertyTransportType, initial: UInt32(0))
        // While AirPods are changing hands, macOS shows a virtual device in their place.
        return [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE, kAudioDeviceTransportTypeVirtual]
            .contains(transport)
    }

    private func isSelectable(_ id: AudioObjectID) -> Bool {
        let canBeDefault = try? id.read(
            kAudioDevicePropertyDeviceCanBeDefaultDevice, scope: Self.output, initial: UInt32(0))
        let isHidden = try? id.read(kAudioDevicePropertyIsHidden, initial: UInt32(0))
        // Our own helper devices are visible to us, but they are not for the user.
        let isOurs = uid(of: id).map(Self.isOurs) ?? false
        return canBeDefault == 1 && isHidden != 1 && !isOurs
    }

    private func describe(_ id: AudioObjectID) -> Device {
        Device(
            id: id,
            uid: uid(of: id) ?? "",
            name: (try? id.readString(kAudioObjectPropertyName)) ?? "?",
            symbol: DeviceSymbol.of(id, isInput: false))
    }

    /// Headphones plugged into the Mac's jack do not make a new device: the built-in one only
    /// changes its data source.
    private func listenToJacks() {
        let builtIn = devices.map(\.id).filter {
            (try? $0.read(kAudioDevicePropertyTransportType, initial: UInt32(0))) == kAudioDeviceTransportTypeBuiltIn
        }
        guard Set(builtIn) != Set(jackListeners.keys) else { return }
        jackListeners = Dictionary(uniqueKeysWithValues: builtIn.compactMap { id in
            listen(id, kAudioDevicePropertyDataSource, scope: Self.output) { [weak self] in self?.reload() }.map { (id, $0) }
        })
    }

    private func listenToVolume() {
        volumeListeners = []
        guard let currentID else { return }
        // Some devices report changes only per channel, hence the plain volume on any element.
        volumeListeners = [
            (Self.volumeSelector, kAudioObjectPropertyElementMain),
            (kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyElementWildcard),
            (kAudioDevicePropertyMute, kAudioObjectPropertyElementWildcard),
        ].compactMap { selector, element in
            listen(currentID, selector, scope: Self.output, element: element) { [weak self] in self?.refreshVolume() }
        }
    }

    private func refreshVolume() {
        delayedRefresh?.cancel()
        // While the slider is being dragged, the device answers with slightly older values,
        // and the knob would jump back. Read the final one a moment later.
        guard ContinuousClock.now - ownChange > .milliseconds(400) else {
            delayedRefresh = Task {
                try? await Task.sleep(for: .milliseconds(450))
                if !Task.isCancelled { refreshVolume() }
            }
            return
        }
        guard let currentID else { return }
        let newVolume = try? currentID.read(Self.volumeSelector, scope: Self.output, initial: Float(0))
        let newMuted = (try? currentID.read(kAudioDevicePropertyMute, scope: Self.output, initial: UInt32(0))).map { $0 == 1 }
        if newVolume != volume { volume = newVolume }
        if newMuted != isMuted { isMuted = newMuted }
    }

    private func listen(
        _ id: AudioObjectID,
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope,
        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain,
        onChange: @escaping @MainActor () -> Void
    ) -> PropertyListener? {
        do {
            return try PropertyListener(id, selector, scope: scope, element: element, onChange: onChange)
        } catch {
            Logger.audio.error("Output updates missing: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private func attempt(_ what: String, _ action: () throws -> Void) {
        do {
            try action()
        } catch {
            Logger.audio.error("Failed to \(what, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }
}
