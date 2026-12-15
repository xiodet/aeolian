import AppKit
import Observation
import os

/// What the window shows and changes: apps, their volumes and the output device.
@MainActor
@Observable
final class MixerStore {
    let monitor = AudioAppMonitor()
    let output: OutputDeviceService
    let volumeKeys: VolumeKeys
    let meters = LevelMeters()
    let microphone = MicrophoneService()
    let notifications: NotificationSounds
    let statistics = StatisticsService()
    /// The rows of the window. Unlike the monitor's list, an app that plays silence is on pause.
    private(set) var apps: [AudioAppMonitor.ListedApp] = []
    private(set) var accessNotice: AccessNotice?
    private(set) var problem: String?
    private var volumes: [String: AppVolume]
    private(set) var pins: Set<String>
    /// Device UID by bundle id, for apps on a device of their own.
    private(set) var appOutputs: [String: String]

    /// Listening anew takes a few seconds, and the notice must not blink meanwhile.
    @ObservationIgnored private var unheard: Set<String> = []
    @ObservationIgnored private let store = VolumeStore()
    @ObservationIgnored private let engine = TapEngine()
    @ObservationIgnored private var wakeWatch: Task<Void, Never>?
    @ObservationIgnored private var sleepWatch: Task<Void, Never>?
    @ObservationIgnored private var meterWork: Task<Void, Never>?
    /// All apps with sound, also silent ones, as the engine sees them.
    @ObservationIgnored private var audioApps: [AudioApp] = []

    init() {
        output = OutputDeviceService()
        notifications = NotificationSounds(output: output)
        volumeKeys = VolumeKeys(output: output)
        volumes = store.load()
        pins = store.pins
        appOutputs = store.outputs
    }

    func start() {
        output.onHoldingChange = { [weak self] in self?.volumeKeys.update() }
        output.start()
        microphone.start()
        notifications.start()
        statistics.state = { [weak self] in
            guard let self else { return (false, 0, 0) }
            return (meterWork != nil, engine.controllingCount, engine.failureCount)
        }
        statistics.start()
        engine.onChange = { [weak self] in self?.refreshStatus() }
        output.onChoice = { [weak self] in self?.engine.moveOutput(to: $0, $1) }
        output.onFollow = { [weak self] in self?.engine.moveOutput(to: $0, .afterInterruption) }
        output.onHold = { [weak self] in self?.engine.coverInterruption() }
        engine.start(output: output.currentID, hadAccessBefore: store.hadAccess) { [weak self] app in
            self?.volume(of: AudioAppMonitor.bundleID(ofAppAt: app.path)).gain ?? 1
        }
        monitor.onChange = { [weak self] apps in
            self?.audioApps = apps
            self?.engine.update(apps)
            self?.applyRoutes()
            self?.refreshStatus()
        }
        monitor.start()
        followDevices()

        sleepWatch = Task { [weak self] in
            let center = NSWorkspace.shared.notificationCenter
            for await _ in center.notifications(named: NSWorkspace.willSleepNotification).map({ _ in () }) {
                self?.engine.prepareForSleep()
            }
        }
        wakeWatch = Task { [weak self] in
            let center = NSWorkspace.shared.notificationCenter
            for await _ in center.notifications(named: NSWorkspace.didWakeNotification).map({ _ in () }) {
                self?.wakeUp()
            }
        }
    }

    /// The window has come to the front. Permissions may have changed while it was closed.
    func recheckPermissions() {
        volumeKeys.update()
        engine.listenAgain()
    }

    /// Reads how each app sounds, 30 times a second, but only while `window` is open.
    func showLevels(in window: NSWindow) {
        guard meterWork == nil else { return }
        meterWork = Task { [weak self] in
            Logger.audio.info("Level bars on")
            GainKernelSetMeasuringBands(true)
            // Whatever gathered while the window was closed is old news.
            _ = await self?.engine.takeBands()
            var last = ContinuousClock.now
            while !Task.isCancelled, window.isVisible, let self {
                try? await Task.sleep(for: .milliseconds(33))
                let bands = await engine.takeBands()
                let now = ContinuousClock.now
                meters.update(bands: bands, seconds: (now - last) / .seconds(1))
                last = now
            }
            Logger.audio.info("Level bars off")
            GainKernelSetMeasuringBands(false)
            self?.meters.clear()
            self?.meterWork = nil
        }
    }

    private func wakeUp() {
        Logger.audio.notice("Woke up")
        output.refreshAfterSleep()
        engine.rebuildAfterSleep(on: output.currentID)
    }

    func volume(of bundleID: String) -> AppVolume {
        volumes[bundleID] ?? AppVolume()
    }

    func setVolume(_ volume: AppVolume, for app: AudioAppMonitor.ListedApp) {
        volumes[app.bundleID] = volume
        engine.setGain(volume.gain, for: app.id)
        store.save(volumes)
    }

    /// A pinned app stays in the list also when it is silent or closed.
    func togglePin(_ app: AudioAppMonitor.ListedApp) {
        pins.formSymmetricDifference([app.bundleID])
        store.pins = pins
        refreshStatus()
    }

    var hasChangedVolumes: Bool { volumes.values.contains { $0.gain != 1 } || !appOutputs.isEmpty }

    /// Every app plays at full volume on the main output again, also the muted ones.
    func resetVolumes() {
        volumes = [:]
        store.save(volumes)
        appOutputs = [:]
        store.outputs = appOutputs
        applyRoutes()
        // Also the apps that are not in the list at the moment.
        engine.resetGains()
    }

    // MARK: Devices of single apps

    /// The device chosen for this app, or nil when it follows the main output.
    func outputUID(of app: AudioAppMonitor.ListedApp) -> String? {
        appOutputs[app.bundleID]
    }

    /// Where the app plays now: its own device if it is here, otherwise the main output.
    func outputID(of app: AudioAppMonitor.ListedApp) -> AudioObjectID? {
        output.devices.first { $0.uid == appOutputs[app.bundleID] }?.id ?? output.currentID
    }

    func setOutput(uid: String?, for app: AudioAppMonitor.ListedApp) {
        appOutputs[app.bundleID] = uid
        store.outputs = appOutputs
        applyRoutes()
    }

    /// A device that comes or goes changes where the apps play.
    private func followDevices() {
        withObservationTracking { _ = output.devices } onChange: { [weak self] in
            Task { @MainActor in self?.followDevices() }
        }
        applyRoutes()
    }

    private func applyRoutes() {
        let apps = audioApps.map { (path: $0.path, bundleID: AudioAppMonitor.bundleID(ofAppAt: $0.path)) }
        let present = output.devices.map { (id: $0.id, uid: $0.uid) }
        engine.setRoutes(AppRouting.routes(choices: appOutputs, apps: apps, present: present))
    }

    func shutDown() async {
        volumeKeys.stopListening()
        await engine.stopAll()
    }

    private func refreshStatus() {
        if engine.isAccessConfirmed, !store.hadAccess { store.hadAccess = true }
        if engine.isAccessConfirmed { statistics.askOnce() }

        let listed = Set(monitor.listedApps.map(\.bundleID))
        let silentPins = pins.subtracting(listed).compactMap(monitor.installedApp)
        apps = (monitor.listedApps + silentPins)
            .map { app in
                var app = app
                app.isPlaying = app.isPlaying && !engine.isQuiet(app.id)
                return app
            }
            .sorted(by: AudioAppMonitor.ListedApp.isBefore)

        let states = monitor.listedApps.filter(\.isPlaying).map { ($0.name, engine.state(of: $0.id)) }
        let silent = monitor.listedApps.filter { engine.state(of: $0.id) == .silent }.map(\.id)
        unheard = unheard.union(silent).intersection(monitor.listedApps.map(\.id))
        accessNotice = AccessNotice.notice(
            isConfirmed: engine.isAccessConfirmed,
            hadAccess: store.hadAccess,
            unheard: apps.filter { unheard.contains($0.id) }.map(\.name))
        problem = states.lazy.compactMap { name, state in
            if case .failed(let message) = state { "\(name): \(message)" } else { nil }
        }.first
    }
}
