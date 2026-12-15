import CoreAudio
import Foundation
import Observation
import os

/// The volume of notification and alert sounds (the alert volume of macOS) and the device they play on.
@MainActor
@Observable
final class NotificationSounds {
    /// 0...100, as in System Settings. Nil if macOS did not tell.
    private(set) var volume: Int?
    /// UID of the chosen device; nil means "same as sound output".
    private(set) var chosenUID = UserDefaults.standard.string(forKey: NotificationSounds.choiceKey)
    private(set) var currentID: AudioObjectID?

    private static let choiceKey = "notificationOutput"
    @ObservationIgnored private var volumeBeforeZero: Int?
    @ObservationIgnored private var listeners: [PropertyListener] = []
    @ObservationIgnored private let output: OutputDeviceService

    init(output: OutputDeviceService) {
        self.output = output
    }

    func start() {
        let selectors = [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultSystemOutputDevice]
        listeners = selectors.compactMap { selector in
            do {
                return try PropertyListener(.system, selector) { [weak self] in self?.route() }
            } catch {
                Logger.audio.error("Notification output updates missing: \(error.localizedDescription, privacy: .public)")
                return nil
            }
        }
        followOutput()
        refreshVolume()
    }

    // MARK: Device

    func choose(uid: String?) {
        chosenUID = uid
        UserDefaults.standard.set(uid, forKey: Self.choiceKey)
        route()
    }

    /// "Same as sound output" follows the device Aeolian plays on, also while Aeolian holds it.
    private func followOutput() {
        withObservationTracking { _ = output.currentID } onChange: { [weak self] in
            Task { @MainActor in
                self?.route()
                self?.followOutput()
            }
        }
        route()
    }

    /// Puts the sounds where they belong. macOS may move them by itself, then they go back.
    private func route() {
        let present = output.devices.compactMap { device in
            (try? device.id.readString(kAudioDevicePropertyDeviceUID)).map { (id: device.id, uid: $0) }
        }
        let system = try? AudioObjectID.system.read(kAudioHardwarePropertyDefaultSystemOutputDevice, initial: AudioObjectID.unknown)
        currentID = system == .unknown ? nil : system
        guard let target = NotificationRouting.target(chosenUID: chosenUID, present: present, mainOutput: output.currentID),
              target != system else { return }
        do {
            try AudioObjectID.system.write(kAudioHardwarePropertyDefaultSystemOutputDevice, target)
            currentID = target
            Logger.audio.notice("Notification sounds moved: to=\(target)")
        } catch {
            Logger.audio.error("Notification output not changed: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: Volume

    /// macOS does not announce changes of the alert volume, so it is read again when the window opens.
    func refreshVolume() {
        let value = run("alert volume of (get volume settings)")?.int32Value
        volume = value.map { Int($0) }
    }

    func setVolume(_ newVolume: Int) {
        let clamped = min(max(newVolume, 0), 100)
        volume = clamped
        _ = run("set volume alert volume \(clamped)")
    }

    func sliderHeld(_ isHeld: Bool) {
        guard let volume, volume > 0 else { return }
        volumeBeforeZero = isHeld ? volume : nil
    }

    func toggleSound() {
        guard let volume else { return }
        if volume > 0 { volumeBeforeZero = volume }
        setVolume(NotificationRouting.afterMuteButton(current: volume, before: volumeBeforeZero))
    }

    /// The alert volume has no Core Audio property. This standard macOS command needs no permission.
    private func run(_ source: String) -> NSAppleEventDescriptor? {
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error {
            Logger.audio.error("Alert volume command failed: \(error, privacy: .public)")
            return nil
        }
        return result
    }
}
