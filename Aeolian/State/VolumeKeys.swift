import AppKit
import ApplicationServices
import Observation
import os

/// Makes the volume keys change the device chosen in Aeolian while macOS keeps its own output
/// on another one. At any other time we do not listen to keys at all.
@MainActor
@Observable
final class VolumeKeys {
    private static let key = "volumeKeys"

    var isEnabled = UserDefaults.standard.object(forKey: key) as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Self.key)
            update()
        }
    }
    /// macOS lets only the apps allowed under Accessibility take key presses.
    private(set) var isAllowed = AXIsProcessTrusted()
    /// Asked for only when the keys would really miss the chosen device.
    var needsPermission: Bool { isEnabled && !isAllowed && output.isHoldingOutput && output.volume != nil }

    private let output: OutputDeviceService
    @ObservationIgnored private let indicator: VolumeIndicator
    @ObservationIgnored private var tap: CFMachPort?
    @ObservationIgnored private var tapSource: CFRunLoopSource?
    @ObservationIgnored private var permissionWatch: Task<Void, Never>?

    init(output: OutputDeviceService) {
        self.output = output
        indicator = VolumeIndicator(output: output)
    }

    func update() {
        let nowAllowed = AXIsProcessTrusted()
        if nowAllowed != isAllowed { isAllowed = nowAllowed }
        if isEnabled, isAllowed, output.isSystemElsewhere {
            startListening()
        } else {
            stopListening()
        }
    }

    func askPermission() {
        // The name of kAXTrustedCheckOptionPrompt: Swift 6 does not accept that C variable.
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        // macOS does not tell us about the answer, so we look for a few minutes.
        permissionWatch?.cancel()
        permissionWatch = Task {
            for _ in 0..<300 where !Task.isCancelled && !isAllowed {
                try? await Task.sleep(for: .seconds(1))
                update()
            }
        }
    }

    func stopListening() {
        guard let tap else { return }
        // From now on macOS shows its own one.
        indicator.hide()
        CGEvent.tapEnable(tap: tap, enable: false)
        if let tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), tapSource, .commonModes) }
        CFMachPortInvalidate(tap)
        self.tap = nil
        tapSource = nil
        Logger.keys.notice("Volume keys: back to macOS")
    }

    private func startListening() {
        guard tap == nil else { return }
        // Only "system defined" events: volume, brightness, play. Ordinary typing never reaches us.
        let mask = CGEventMask(1) << CGEventMask(NSEvent.EventType.systemDefined.rawValue)
        // A C callback cannot capture anything, so it gets a pointer to us. We live as long as the app.
        let newTap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
            callback: { _, type, event, pointer in
                guard let pointer else { return Unmanaged.passUnretained(event) }
                let keys = Unmanaged<VolumeKeys>.fromOpaque(pointer).takeUnretainedValue()
                let key = VolumeKey(type: type, event: event)
                // The tap is attached to the main run loop, so we are on the main thread already.
                let isTaken = MainActor.assumeIsolated { keys.receive(type, key) }
                return isTaken ? nil : Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque())
        guard let newTap else {
            Logger.keys.error("Volume keys: macOS refused the event tap")
            return
        }
        tap = newTap
        tapSource = CFMachPortCreateRunLoopSource(nil, newTap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), tapSource, .commonModes)
        CGEvent.tapEnable(tap: newTap, enable: true)
        Logger.keys.notice("Volume keys: for the chosen device")
    }

    /// Returns true when macOS must not see the key.
    private func receive(_ type: CGEventType, _ key: VolumeKey?) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            Logger.keys.notice("Volume keys: tap was switched off, type=\(type.rawValue)")
            // Gone if the permission was taken away, otherwise switched on again.
            update()
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        guard let key, key.isOurs(isSystemElsewhere: output.isSystemElsewhere, canSetVolume: output.volume != nil)
        else { return false }
        // Core Audio may take a moment, and macOS switches off taps that answer slowly.
        if key.isPressed { Task { apply(key) } }
        return true
    }

    private func apply(_ key: VolumeKey) {
        guard let volume = output.volume else { return }
        switch key.kind {
        case .mute:
            if !key.isRepeat { output.toggleSound() }
        case .up:
            output.moveSlider(to: key.volume(after: volume))
        case .down:
            // While muted it is silent already, and the level to return to stays.
            if output.isMuted != true { output.moveSlider(to: key.volume(after: volume)) }
        }
        Logger.keys.notice("""
            Volume key \(String(describing: key.kind), privacy: .public): device=\(self.output.currentID ?? 0) \
            from=\(volume) to=\(self.output.volume ?? -1) muted=\(self.output.isMuted ?? false)
            """)
        indicator.show()
    }
}

private extension VolumeKey {
    init?(type: CGEventType, event: CGEvent) {
        // 8 marks the special keys of the keyboard (NX_SUBTYPE_AUX_CONTROL_BUTTONS).
        guard type.rawValue == NSEvent.EventType.systemDefined.rawValue,
              let event = NSEvent(cgEvent: event), event.subtype.rawValue == 8 else { return nil }
        var modifiers: Modifiers = []
        if event.modifierFlags.contains(.shift) { modifiers.insert(.shift) }
        if event.modifierFlags.contains(.option) { modifiers.insert(.option) }
        if !event.modifierFlags.isDisjoint(with: [.command, .control]) { modifiers.insert(.commandOrControl) }
        self.init(data: event.data1, modifiers: modifiers)
    }
}
