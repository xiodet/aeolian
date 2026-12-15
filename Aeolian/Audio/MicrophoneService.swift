import AudioToolbox
import CoreAudio
import Foundation
import Observation
import os

/// The microphones, the system microphone and its level. By default only shows them. Once the
/// user picks one here, it holds when headphones connect and macOS takes their microphone.
@MainActor
@Observable
final class MicrophoneService {
    struct Device: Identifiable, Equatable {
        let id: AudioObjectID
        let uid: String
        let name: String
        let symbol: String
    }

    private(set) var devices: [Device] = []
    private(set) var currentID: AudioObjectID?
    /// Nil when the device has no level of its own.
    private(set) var volume: Float?

    private static let choiceKey = "chosenMicrophone"
    /// The earlier setting "Use the Mac's microphone with headphones".
    private static let oldSettingKey = "macMicrophone"

    @ObservationIgnored private var chosenUID = UserDefaults.standard.string(forKey: MicrophoneService.choiceKey) {
        didSet { UserDefaults.standard.set(chosenUID, forKey: Self.choiceKey) }
    }
    @ObservationIgnored private var listeners: [PropertyListener] = []
    @ObservationIgnored private var volumeListeners: [PropertyListener] = []
    /// When each microphone appeared, by UID. Nil for those present at launch.
    @ObservationIgnored private var connectedAt: [String: ContinuousClock.Instant?] = [:]

    private static let input = kAudioObjectPropertyScopeInput
    private static let volumeSelector = kAudioHardwareServiceDeviceProperty_VirtualMainVolume

    func start() {
        listeners = [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultInputDevice].compactMap { selector in
            do {
                return try PropertyListener(.system, selector) { [weak self] in self?.reload() }
            } catch {
                Logger.audio.error("Microphone updates missing: \(error.localizedDescription, privacy: .public)")
                return nil
            }
        }
        reload()
        if UserDefaults.standard.bool(forKey: Self.oldSettingKey) {
            UserDefaults.standard.removeObject(forKey: Self.oldSettingKey)
            if let mac = devices.first(where: { $0.symbol == "laptopcomputer" }) { select(mac) }
        }
    }

    /// Makes `device` the system microphone and remembers it as the user's choice.
    func select(_ device: Device) {
        chosenUID = device.uid
        setSystemMicrophone(device.id)
    }

    func setVolume(_ newVolume: Float) {
        guard let currentID, volume != nil else { return }
        volume = newVolume
        do {
            try currentID.write(Self.volumeSelector, scope: Self.input, newVolume)
        } catch {
            Logger.audio.error("Microphone level not changed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func reload() {
        let ids = (try? AudioObjectID.system.readObjectIDs(kAudioHardwarePropertyDevices)) ?? []
        let newDevices = ids.filter(Self.isSelectable).compactMap(Self.describe)
        let isStarting = connectedAt.isEmpty && devices.isEmpty
        notePresence(of: newDevices, isFirst: isStarting)
        if newDevices != devices { devices = newDevices }

        let systemID = (try? AudioObjectID.system.read(kAudioHardwarePropertyDefaultInputDevice, initial: AudioObjectID.unknown))
            .flatMap { $0 == .unknown ? nil : $0 }
        if systemID != currentID {
            currentID = systemID
            listenToVolume()
        }
        holdChoice(isStarting: isStarting)
    }

    private func holdChoice(isStarting: Bool) {
        guard let current = devices.first(where: { $0.id == currentID }) else { return }
        let chosen = devices.first { $0.uid == chosenUID }
        let since = { (uid: String?) in uid.flatMap { self.connectedAt[$0] ?? nil }.map { (ContinuousClock.now - $0) / .seconds(1) } }
        switch MicrophoneChoice.verdict(
            hasChoice: chosenUID != nil,
            isChosenCurrent: current.uid == chosenUID,
            isChosenPresent: chosen != nil,
            secondsSinceCurrentConnected: since(current.uid),
            secondsSinceChosenConnected: since(chosen?.uid),
            isStarting: isStarting)
        {
        case .keep:
            break
        case .restoreChosen:
            guard let chosen else { return }
            Logger.audio.notice("Microphone back to the chosen one: from=\(current.name, privacy: .public) to=\(chosen.name, privacy: .public)")
            setSystemMicrophone(chosen.id)
        case .adoptAsChoice:
            Logger.audio.notice("Microphone chosen outside Aeolian: \(current.name, privacy: .public)")
            chosenUID = current.uid
        }
    }

    private func setSystemMicrophone(_ id: AudioObjectID) {
        do {
            try AudioObjectID.system.write(kAudioHardwarePropertyDefaultInputDevice, id)
        } catch {
            Logger.audio.error("Microphone not changed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// A microphone that was not here a moment ago has just connected.
    private func notePresence(of devices: [Device], isFirst: Bool) {
        let uids = Set(devices.map(\.uid))
        for uid in uids where connectedAt[uid] == nil {
            connectedAt[uid] = .some(isFirst ? nil : ContinuousClock.now)
        }
        // Gone devices are forgotten, so their return counts as a new connection.
        for uid in connectedAt.keys where !uids.contains(uid) { connectedAt[uid] = nil }
    }

    private func listenToVolume() {
        volumeListeners = []
        refreshVolume()
        guard let currentID else { return }
        volumeListeners = [Self.volumeSelector].compactMap {
            try? PropertyListener(currentID, $0, scope: Self.input) { [weak self] in self?.refreshVolume() }
        }
    }

    private func refreshVolume() {
        var settable: DarwinBoolean = false
        var address = AudioObjectPropertyAddress(mSelector: Self.volumeSelector, mScope: Self.input, mElement: kAudioObjectPropertyElementMain)
        guard let currentID, AudioObjectIsPropertySettable(currentID, &address, &settable) == noErr, settable.boolValue else {
            volume = nil
            return
        }
        let newVolume = try? currentID.read(Self.volumeSelector, scope: Self.input, initial: Float(0))
        if newVolume != volume { volume = newVolume }
    }

    private static func isSelectable(_ id: AudioObjectID) -> Bool {
        let streams = try? id.readObjectIDs(kAudioDevicePropertyStreams, scope: input)
        let canBeDefault = try? id.read(kAudioDevicePropertyDeviceCanBeDefaultDevice, scope: input, initial: UInt32(0))
        let isHidden = try? id.read(kAudioDevicePropertyIsHidden, initial: UInt32(0))
        let uid = try? id.readString(kAudioDevicePropertyDeviceUID)
        // Our own helper devices have inputs too, but they are not microphones.
        let isOurs = uid?.hasPrefix("io.github.xiodet.aeolian.") ?? false
        return !(streams ?? []).isEmpty && canBeDefault == 1 && isHidden != 1 && !isOurs
    }

    private static func describe(_ id: AudioObjectID) -> Device? {
        guard let uid = try? id.readString(kAudioDevicePropertyDeviceUID) else { return nil }
        return Device(id: id, uid: uid, name: (try? id.readString(kAudioObjectPropertyName)) ?? "?", symbol: DeviceSymbol.of(id, isInput: true))
    }
}
