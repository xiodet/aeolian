import CoreAudio
import os

/// Puts every playing app under control. A silent app's tap stands by, so that the Mac can sleep.
@MainActor
final class TapEngine {
    /// Called when some session changes its state.
    var onChange: () -> Void = {}
    /// The sound of at least one app has reached us, so access to system audio is granted.
    private(set) var isAccessConfirmed = false

    private var sessions: [String: AppSession] = [:]
    private var releases: [String: Task<Void, Never>] = [:]
    /// How long a silent app's tap keeps running. While it runs, the sound returns at once;
    /// a stopped one needs 0.25-0.5 s. But it delays idle sleep and keeps the recording sign on.
    private static let warmPeriod = Duration.seconds(120)
    private var apps: [AudioApp] = []
    private var gain: (AudioApp) -> Float = { _ in 1 }
    private var hadAccessBefore = false
    private var preparation: Task<Void, Never>?
    /// Grows with every change of the output: what was built before it no longer fits.
    private var outputVersion = 0

    private var output: Output?
    private var sampleRateListener: PropertyListener?
    /// Apps the user sent to a device of their own, by app path. The others play on `output`.
    private var routes: [String: AudioObjectID] = [:]
    private var routeRates: [AudioObjectID: (rate: Float64, listener: PropertyListener?)] = [:]
    private var appMoves: [String: Task<Void, Never>] = [:]
    private var move: Task<Void, Never>?
    /// Tells the system about the new output. Must not get lost when one move interrupts another.
    private var pendingSystemChange: (change: () -> Void, mayBePulledBack: Bool)?
    /// A move has silenced everything for the moment.
    private var isQuiet = false
    private var interruptedAt: ContinuousClock.Instant?
    /// Sessions that have failed in this launch, for the anonymous statistics.
    private(set) var failureCount = 0
    private var failedSessions: Set<ObjectIdentifier> = []
    var controllingCount: Int { sessions.values.filter { $0.state == .controlling }.count }
    /// We are quitting: apps that start playing now are not ours any more.
    private var isStopped = false

    private struct Output: Equatable {
        let device: AudioObjectID
        let sampleRate: Float64
    }

    /// `hadAccessBefore`: we have controlled some app before this launch.
    func start(output device: AudioObjectID?, hadAccessBefore: Bool, gain: @escaping (AudioApp) -> Float) {
        self.gain = gain
        self.hadAccessBefore = hadAccessBefore
        setOutput(device)
    }

    func update(_ apps: [AudioApp]) {
        guard !isStopped else { return }
        self.apps = apps
        for app in apps where app.isPlaying {
            if let release = releases.removeValue(forKey: app.path) {
                release.cancel()
                sessions[app.path]?.measureWarmStart()
            }
            control(app)
        }
        for app in apps where !app.isPlaying {
            if let session = sessions[app.path], !session.isStandby, releases[app.path] == nil {
                standByLater(app.path)
            }
        }
        let running = Set(apps.map(\.path))
        for path in sessions.keys where !running.contains(path) {
            releases.removeValue(forKey: path)?.cancel()
            let gone = sessions.removeValue(forKey: path)
            Task { await gone?.stop() }
        }
        prepareSoon()
    }

    /// Building a tap takes 0.1-0.7 s, and meanwhile the app would play by itself. So for open apps
    /// it is built in advance. It waits for a calm moment, so as not to disturb the sound.
    private func prepareSoon() {
        preparation?.cancel()
        preparation = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            prepareForSilentApps()
        }
    }

    private func prepareForSilentApps() {
        // Before the first permission there is nothing to prepare, and we should not ask for it early.
        guard !isStopped, isAccessConfirmed || hadAccessBefore else { return }
        for app in apps where !app.isPlaying && Self.isUserApp(app) {
            guard let session = sessions[app.path] else {
                replace(nil, with: app, .standby)
                continue
            }
            let fits = session.outputVersion == outputVersion
                && session.output == device(for: app.path)
                && session.processes == Set(app.processes.map(\.objectID))
            if session.isStandby, !fits { replace(session, with: app, .standby) }
        }
    }

    /// Audio drivers are among the apps too, but the user does not listen to them.
    private static func isUserApp(_ app: AudioApp) -> Bool {
        !app.path.hasPrefix("/Library/")
    }

    func setGain(_ gain: Float, for path: String) {
        sessions[path]?.gain = gain
    }

    func resetGains() {
        for session in sessions.values { session.gain = 1 }
    }

    func state(of path: String) -> AppSession.State? {
        sessions[path]?.state
    }

    /// Loudest sample of each app in each band since the last call, by app path.
    func takeBands() async -> [String: [Float]] {
        var bands: [String: [Float]] = [:]
        for (path, session) in sessions { bands[path] = await session.takeBands() }
        return bands
    }

    func isQuiet(_ path: String) -> Bool {
        sessions[path]?.isQuiet ?? false
    }

    /// Gives the sound back to every app. Call before quitting.
    func stopAll() async {
        isStopped = true
        move?.cancel()
        preparation?.cancel()
        appMoves.values.forEach { $0.cancel() }
        releases.values.forEach { $0.cancel() }
        releases = [:]
        let stopping = sessions.values
        sessions = [:]
        await withTaskGroup(of: Void.self) { group in
            for session in stopping { group.addTask { await session.stop() } }
        }
    }

    private func control(_ app: AudioApp) {
        let current = sessions[app.path]
        let playing = app.processes.filter(\.isPlaying).map(\.objectID)
        // A new helper process may start playing later. The old tap does not hear it.
        let fits = !(current?.isStandby ?? false)
            || (current?.outputVersion == outputVersion && current?.output == device(for: app.path))
        if let current, current.processes.isSuperset(of: playing), !current.hasFailed, fits {
            if current.isStandby { current.resume(accessConfirmed: isAccessConfirmed) }
            return
        }

        replace(current, with: app)
    }

    @discardableResult
    private func replace(_ old: AppSession?, with app: AudioApp, _ start: AppSession.Start = .now) -> AppSession? {
        guard let device = device(for: app.path) else { return nil }
        let session = AppSession(
            name: app.path,
            processes: app.processes.map(\.objectID),
            output: device,
            outputVersion: outputVersion,
            gain: gain(app),
            previous: old,
            accessConfirmed: isAccessConfirmed,
            hadAccessBefore: hadAccessBefore
        ) { [weak self] in self?.sessionChanged() }
        sessions[app.path] = session
        session.start(start)
        return session
    }

    private func sessionChanged() {
        for session in sessions.values where session.hasFailed {
            if failedSessions.insert(ObjectIdentifier(session)).inserted { failureCount += 1 }
        }
        if sessions.values.contains(where: { $0.state == .controlling }) { isAccessConfirmed = true }
        onChange()
    }

    /// Listens anew to the apps we have not heard: access may have been given in the meantime.
    /// They play by themselves, so this changes nothing in the sound.
    func listenAgain() {
        guard !isStopped, !isAccessConfirmed else { return }
        for app in apps {
            guard let session = sessions[app.path], session.state == .silent else { continue }
            replace(nil, with: app)
            Task { await session.stop() }
        }
    }

    /// Waits, because people often pause for a moment and go on.
    private func standByLater(_ path: String) {
        releases[path] = Task {
            try? await Task.sleep(for: Self.warmPeriod)
            guard !Task.isCancelled else { return }
            releases[path] = nil
            sessions[path]?.standBy()
        }
    }

    /// Stops everything nobody listens to. Nothing of ours may run needlessly in a sleeping Mac.
    func prepareForSleep() {
        for (path, release) in releases {
            release.cancel()
            sessions[path]?.standBy()
        }
        releases = [:]
    }

    // MARK: Output device

    /// How the sound gets to another device.
    enum Transition {
        /// The system output stays as it is, so nothing interrupts the apps: no pause at all.
        case crossfade
        /// We change the system output too. Every app then reopens its sound, so there is a short
        /// pause. `mayBePulledBack`: macOS may return its output to AirPods and interrupt them again.
        case changeSystem(() -> Void, mayBePulledBack: Bool)
        /// The system output has already changed, and the apps are being interrupted right now.
        case afterInterruption
    }

    func moveOutput(to device: AudioObjectID?, _ transition: Transition) {
        setOutput(device)
        moveSessions(transition)
    }

    /// Sleep may leave our devices dead although they look alive, so build everything anew.
    func rebuildAfterSleep(on device: AudioObjectID?) {
        setOutput(device)
        moveSessions(.afterInterruption, includingRouted: true)
    }

    /// The system output went elsewhere and we stay. Apps reopen their sound for the new device,
    /// which cuts it for a moment. A short fade hides the cut.
    func coverInterruption() {
        interruptedAt = .now
        // During a move everything is quiet anyway, and the move waits long enough by itself.
        guard !isQuiet else { return }
        let current = sessions
        Task {
            for session in current.values { await session.fadeOut(seconds: Self.quickFade) }
            try? await Task.sleep(for: Self.appsReopenSound)
            // A session replaced in the meantime must stay silent.
            for (path, session) in current where sessions[path] === session { await session.fadeBackIn() }
        }
    }

    /// Apps need 50-90 ms after a change of the system output (from the log), plus a margin.
    private static let appsReopenSound = Duration.milliseconds(150)
    /// macOS usually pulls its output back 150-250 ms after our change (from the log).
    private static let pullBackLimit = Duration.milliseconds(500)
    /// For when the apps are about to be cut off.
    private static let quickFade = 0.025

    /// `includingRouted`: also the apps on a device of their own. A new main output does not concern them.
    private func moveSessions(_ requested: Transition, includingRouted: Bool = false) {
        guard !isStopped else { return }
        move?.cancel()
        preparation?.cancel()
        outputVersion += 1
        isQuiet = false
        var transition = requested
        switch requested {
        case .crossfade: pendingSystemChange = nil
        case .changeSystem(let change, let mayBePulledBack): pendingSystemChange = (change, mayBePulledBack)
        case .afterInterruption:
            if let (change, mayBePulledBack) = pendingSystemChange {
                transition = .changeSystem(change, mayBePulledBack: mayBePulledBack)
            }
        }

        var old: [AppSession] = []
        var new: [AppSession] = []
        // An app that has just been interrupted counts as silent for a moment, so move them all.
        for (path, session) in sessions {
            // Nobody hears these. They are built again after the move, so as not to disturb it.
            guard !session.isStandby else { continue }
            guard includingRouted || routes[path] == nil else { continue }
            guard let app = apps.first(where: { $0.path == path }) else { continue }
            appMoves.removeValue(forKey: path)?.cancel()
            old.append(session)
            if let replacement = replace(session, with: app, .heldBack) { new.append(replacement) }
        }
        move = Task { [old, new] in
            if case .afterInterruption = transition {
                for session in old { await session.fadeOut(seconds: Self.quickFade) }
            }
            // Otherwise the old device keeps playing while the new one gets ready.
            while new.contains(where: { !$0.isPrepared }), !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(5))
            }
            guard !Task.isCancelled else { return }

            let quietFrom = ContinuousClock.now
            switch transition {
            case .crossfade:
                for session in old { await session.fadeOut(seconds: AppSession.switchFade) }
            case .changeSystem(let change, let mayBePulledBack):
                await changeSystem(change, mayBePulledBack: mayBePulledBack && !new.isEmpty, fadingOut: old)
            case .afterInterruption:
                break
            }
            guard !Task.isCancelled else { return }
            isQuiet = false
            new.forEach { $0.release() }
            prepareSoon()
            let kind = switch transition {
            case .crossfade: "crossfade"
            case .changeSystem(_, let mayBePulledBack): mayBePulledBack ? "changeSystem, wait" : "changeSystem"
            case .afterInterruption: "afterInterruption"
            }
            Logger.audio.notice("""
                Output moved: device=\(self.output?.device ?? 0) rate=\(self.output?.sampleRate ?? 0) \
                how=\(kind, privacy: .public) apps=\(new.count) \
                quiet=\((ContinuousClock.now - quietFrom).description, privacy: .public)
                """)
        }
    }

    private func changeSystem(_ change: () -> Void, mayBePulledBack: Bool, fadingOut old: [AppSession]) async {
        for session in old { await session.fadeOut(seconds: AppSession.switchFade) }
        if !old.isEmpty { try? await Task.sleep(for: .seconds(AppSession.switchFade)) }
        guard !Task.isCancelled else { return }
        pendingSystemChange = nil
        isQuiet = true
        let changedAt = ContinuousClock.now
        change()
        guard !old.isEmpty else { return }
        // Two interruptions in one pause sound better than two pauses.
        while mayBePulledBack, !Task.isCancelled, interruptedAt.map({ $0 < changedAt }) ?? true,
              ContinuousClock.now - changedAt < Self.pullBackLimit {
            try? await Task.sleep(for: .milliseconds(5))
        }
        let lastInterruption = max(changedAt, interruptedAt ?? changedAt)
        try? await Task.sleep(until: lastInterruption + Self.appsReopenSound)
    }

    // MARK: Devices of single apps

    private func device(for path: String) -> AudioObjectID? {
        routes[path] ?? output?.device
    }

    /// Sends apps to devices of their own, by app path. Apps left out play on the main output.
    /// Only the apps whose device changes are moved, the others play on undisturbed.
    func setRoutes(_ newRoutes: [String: AudioObjectID]) {
        guard newRoutes != routes, !isStopped else { return }
        let changed = Set(newRoutes.keys).union(routes.keys).filter { newRoutes[$0] != routes[$0] }
        routes = newRoutes
        listenToRouteRates()
        for path in changed { moveApp(path) }
    }

    /// The same as a move of the main output, for one app: the new tap gets ready, then the old one
    /// fades out and the new one takes over.
    private func moveApp(_ path: String) {
        guard let session = sessions[path], let app = apps.first(where: { $0.path == path }) else { return }
        appMoves.removeValue(forKey: path)?.cancel()
        guard !session.isStandby else {
            replace(session, with: app, .standby)
            return
        }
        guard let new = replace(session, with: app, .heldBack) else { return }
        appMoves[path] = Task {
            while !new.isPrepared, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(5))
            }
            guard !Task.isCancelled else { return }
            await session.fadeOut(seconds: AppSession.switchFade)
            guard !Task.isCancelled else { return }
            new.release()
            appMoves[path] = nil
            Logger.audio.notice("App moved: device=\(new.output) app=\(path, privacy: .private)")
        }
    }

    /// A tap plays at one sample rate, so a device of a single app is watched like the main output.
    private func listenToRouteRates() {
        let devices = Set(routes.values)
        for device in routeRates.keys where !devices.contains(device) { routeRates[device] = nil }
        for device in devices where routeRates[device] == nil {
            let listener = try? PropertyListener(device, kAudioDevicePropertyNominalSampleRate) { [weak self] in
                self?.routeRateMayHaveChanged(device)
            }
            routeRates[device] = (Self.sampleRate(of: device), listener)
        }
    }

    private func routeRateMayHaveChanged(_ device: AudioObjectID) {
        guard let known = routeRates[device] else { return }
        let newRate = Self.sampleRate(of: device)
        guard newRate != known.rate, newRate > 0 else { return }
        routeRates[device] = (newRate, known.listener)
        for (path, routed) in routes where routed == device { moveApp(path) }
    }

    private func setOutput(_ device: AudioObjectID?) {
        output = device.map { Output(device: $0, sampleRate: Self.sampleRate(of: $0)) }
        sampleRateListener = device.flatMap {
            try? PropertyListener($0, kAudioDevicePropertyNominalSampleRate) { [weak self] in
                self?.sampleRateMayHaveChanged()
            }
        }
    }

    /// A tap plays at one sample rate. A call turns AirPods into a headset with another one.
    private func sampleRateMayHaveChanged() {
        guard let output else { return }
        let newRate = Self.sampleRate(of: output.device)
        guard newRate != output.sampleRate, newRate > 0 else { return }
        self.output = Output(device: output.device, sampleRate: newRate)
        moveSessions(.afterInterruption)
    }

    private static func sampleRate(of device: AudioObjectID) -> Float64 {
        (try? device.read(kAudioDevicePropertyNominalSampleRate, initial: Float64(0))) ?? 0
    }
}
