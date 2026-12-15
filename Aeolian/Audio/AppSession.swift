import CoreAudio
import os

/// Keeps one app under control: starts its tap, waits for the sound and takes over.
/// While the app is silent, the session stands by: everything is built, but nothing runs.
@MainActor
final class AppSession {
    enum State: Equatable {
        /// Ready for the app to play.
        case standby
        case waiting
        /// The app has been playing for a while, but we hear nothing.
        case silent
        case controlling
        case failed(String)
    }

    enum Start {
        case now
        /// Gets ready, but takes over only after `release()`.
        case heldBack
        case standby
    }

    var hasFailed: Bool {
        if case .failed = state { true } else { false }
    }

    let processes: Set<AudioObjectID>
    /// The device this session plays on.
    let output: AudioObjectID
    /// Which state of the output this session was built for. See `TapEngine.outputVersion`.
    let outputVersion: Int
    private(set) var state = State.waiting
    private(set) var isStandby = false
    /// The app keeps its audio running, but there is no sound in it. Many apps do that for 10-20
    /// seconds after a pause.
    private(set) var isQuiet = false
    /// The tap runs, or has failed. Either way there is nothing more to wait for.
    private(set) var isPrepared = false
    var gain: Float {
        didSet { Task { await self.tap.setGain(self.gain) } }
    }

    /// Between two devices the app is not audible itself, so the fade can be long and soft.
    static let switchFade = 0.12
    private static let takeoverFade = 0.008

    private let tap: AppTap
    private var accessConfirmed: Bool
    /// We controlled some app before this launch.
    private let hadAccessBefore: Bool
    private let onChange: () -> Void
    private var previous: AppSession?
    private var work: Task<Void, Never>?
    private var quietWatch: Task<Void, Never>?
    private var isHeldBack = false
    private var isSwitchingOutput = false
    private var isReplaced = false

    /// `previous` is an older session of the same app. It lets go only after we have the sound:
    /// in between, a quiet app would be heard at full volume.
    init(
        name: String,
        processes: [AudioObjectID],
        output: AudioObjectID,
        outputVersion: Int,
        gain: Float,
        previous: AppSession?,
        accessConfirmed: Bool,
        hadAccessBefore: Bool,
        onChange: @escaping () -> Void
    ) {
        self.processes = Set(processes)
        self.output = output
        self.outputVersion = outputVersion
        self.gain = gain
        self.previous = previous
        self.accessConfirmed = accessConfirmed
        self.hadAccessBefore = hadAccessBefore
        self.onChange = onChange
        tap = AppTap(name: name, processes: processes, output: output)
    }

    func start(_ start: Start = .now) {
        isStandby = start == .standby
        isHeldBack = start == .heldBack
        isSwitchingOutput = isHeldBack
        work = Task {
            do {
                if start == .standby {
                    try await tap.prepare()
                    set(.standby)
                } else {
                    try await tap.start(gain: gain)
                    // The slider may have moved while the tap was starting.
                    await tap.setGain(gain)
                    isPrepared = true
                    while isHeldBack, !Task.isCancelled {
                        try? await Task.sleep(for: .milliseconds(5))
                    }
                    try await takeOver()
                }
            } catch {
                await fail(error)
            }
            isPrepared = true
            await previous?.stop(isReplaced: isReplaced || state == .controlling)
            previous = nil
        }
    }

    func release() {
        isHeldBack = false
    }

    /// The app has fallen silent. A running audio device would keep the Mac awake.
    func standBy() {
        isStandby = true
        let earlier = work
        earlier?.cancel()
        work = Task {
            await earlier?.value
            guard !hasFailed else { return }
            await tap.standBy()
            set(.standby)
        }
    }

    /// The app plays again. Everything is ready, so we silence it at once: waiting for its sound
    /// first would let it play by itself, and then our copy would repeat the last moment.
    /// Until some app has been heard since our launch, we listen first (see `Takeover`).
    func resume(accessConfirmed: Bool) {
        isStandby = false
        isSwitchingOutput = false
        self.accessConfirmed = accessConfirmed
        let earlier = work
        work = Task {
            await earlier?.value
            guard !hasFailed, !Task.isCancelled else { return }
            do {
                set(.waiting)
                guard accessConfirmed else {
                    try await tap.resumeListening(gain: gain)
                    try await takeOver()
                    return
                }
                try await tap.resume(gain: gain, fadeSeconds: Self.takeoverFade)
                await tap.logFirstSound()
                guard !Task.isCancelled else { return }
                set(.controlling)
            } catch {
                await fail(error)
            }
        }
    }

    func takeBands() async -> [Float] {
        await tap.takeBands()
    }

    /// The app plays again and we were still running. Only for the log.
    func measureWarmStart() {
        Task { await tap.measureFirstSound() }
    }

    func stop(isReplaced: Bool = false) async {
        self.isReplaced = isReplaced
        quietWatch?.cancel()
        work?.cancel()
        await work?.value
        await tap.stop(isReplaced: isReplaced)
    }

    /// Glides to silence. The app itself stays muted.
    func fadeOut(seconds: Double) async {
        await previous?.fadeOut(seconds: seconds)
        await tap.setAudible(false, fadeSeconds: seconds)
    }

    func fadeBackIn() async {
        await tap.setAudible(true, fadeSeconds: Self.switchFade)
    }

    private func takeOver() async throws {
        var silentChecks = 0
        var hasGivenBack = false
        while !Task.isCancelled {
            let immediately = !hasGivenBack && Takeover.silencesFirst(
                gain: gain, isSwitchingOutput: isSwitchingOutput,
                accessConfirmed: accessConfirmed, hadAccessBefore: hadAccessBefore)
            let fade = isSwitchingOutput ? Self.switchFade : Self.takeoverFade
            if try await tap.takeOverIfReady(immediately: immediately, fadeSeconds: fade) == .controlling {
                // Access may have been taken away since last time. Then the app must not stay mute.
                if immediately, !accessConfirmed, await !soundArrives() {
                    await tap.giveBack()
                    hasGivenBack = true
                    continue
                }
                set(.controlling)
                return
            }
            // About 3 seconds of "the app plays, but we hear nothing". After that a pause changes
            // nothing: otherwise the request for access would vanish before anyone reads it.
            // In a call nobody may be talking, so that silence means nothing.
            if state != .silent {
                let shouldBeHeard = await tap.isAppPlaying()
                let isInCall = await tap.isAppUsingMicrophone()
                silentChecks = shouldBeHeard && !isInCall ? silentChecks + 1 : 0
                set(silentChecks >= 150 ? .silent : .waiting)
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    /// About 3 seconds of the app playing, not counting the silence of a call.
    private func soundArrives() async -> Bool {
        let before = await tap.signalCount()
        var silentChecks = 0
        while !Task.isCancelled {
            if await tap.signalCount() > before { return true }
            let shouldBeHeard = await tap.isAppPlaying()
            let isInCall = await tap.isAppUsingMicrophone()
            silentChecks = shouldBeHeard && !isInCall ? silentChecks + 1 : 0
            if silentChecks >= 150 { return false }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return true
    }

    private func fail(_ error: Error) async {
        await tap.stop()
        set(.failed(error.localizedDescription))
    }

    private func set(_ newState: State) {
        guard state != newState else { return }
        state = newState
        quietWatch?.cancel()
        isQuiet = false
        if newState == .controlling { watchForQuiet() }
        onChange()
    }

    private func watchForQuiet() {
        quietWatch = Task { [weak self, tap] in
            var lastCount = await tap.signalCount()
            var heardAt = ContinuousClock.now
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                let count = await tap.signalCount()
                if count != lastCount { heardAt = .now }
                lastCount = count
                // Shorter silences happen between tracks.
                var quiet = ContinuousClock.now - heardAt > .milliseconds(1500)
                // In a call nobody may be talking for a while, and that is not a pause.
                if quiet, await tap.isAppUsingMicrophone() { quiet = false }
                guard let self, !Task.isCancelled else { return }
                if quiet != isQuiet {
                    isQuiet = quiet
                    onChange()
                }
            }
        }
    }
}
