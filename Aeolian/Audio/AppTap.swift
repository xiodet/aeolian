import CoreAudio
import Foundation
import os

/// Takes over the sound of one app and plays it back at a different volume.
///
/// Chain: app → tap → private aggregate device (tap + `output`) → IOProc → speakers.
/// It is an actor: its calls run one at a time, so start and stop can never overlap.
actor AppTap {
    enum Phase: Sendable {
        /// Listening without changing anything. The app still plays by itself at 100%.
        case waitingForSignal
        /// The app's own output is muted and we play it instead.
        case controlling
    }

    /// How much sound we process at a time. Smaller means less delay, but more frequent work.
    private static let bufferFrames: UInt32 = 128

    /// Core Audio calls can block (for example while the permission prompt is open),
    /// so the actor runs on its own queue instead of Swift's shared thread pool.
    private let queue = DispatchSerialQueue(label: "io.github.xiodet.aeolian.apptap")
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private let name: String
    private let processes: [AudioObjectID]
    private let output: AudioObjectID
    /// Listens to the app and plays its sound at our volume.
    private let player = TapResources()
    /// Only silences the app's own output, and only while it runs. It is separate, because changing
    /// `muteBehavior` of a running tap makes the system mute, unmute and mute the app again.
    private let muter = TapResources()
    private(set) var phase = Phase.waitingForSignal
    private var fadeOutSeconds = 0.008
    /// The counter never resets, so we remember where it was when the device started.
    private var signalsAtStart: UInt64 = 0

    /// `processes` are all processes of one app. `name` is only for the log.
    /// We play on `output`, wherever the app itself plays.
    init(name: String, processes: [AudioObjectID], output: AudioObjectID) {
        self.name = name
        self.processes = processes
        self.output = output
    }

    /// Starts listening only. Without permission a tap may deliver only silence, and muting
    /// the app then would leave the user with no sound at all.
    func start(gain: Float) throws {
        do {
            try prepare(player, muteBehavior: .unmuted)
            GainKernelSetTargetGain(player.kernel!, gain)
            try player.startDevice()
            // Prepared in advance, so that muting later is a single quick step.
            try prepare(muter, muteBehavior: .mutedWhenTapped)
        } catch {
            Logger.audio.error("Tap failed: \(error.localizedDescription, privacy: .public)")
            destroyAll()
            throw error
        }
    }

    /// Creates the whole chain, but does not start it. Our output stays off until enabled.
    private func prepare(_ resources: TapResources, muteBehavior: CATapMuteBehavior) throws {
        let description = CATapDescription(stereoMixdownOfProcesses: processes)
        description.name = "Aeolian \(name)"
        description.isPrivate = true
        description.muteBehavior = muteBehavior
        try checkStatus(AudioHardwareCreateProcessTap(description, &resources.tapID), "create tap")

        let format = try resources.tapID.read(kAudioTapPropertyFormat, initial: AudioStreamBasicDescription())
        let isFloat32 = format.mFormatID == kAudioFormatLinearPCM
            && format.mFormatFlags & kAudioFormatFlagIsFloat != 0
            && format.mBitsPerChannel == 32
        guard isFloat32, format.mChannelsPerFrame > 0 else { throw AudioError.unsupportedFormat }

        let createdAt = ContinuousClock.now
        resources.aggregateID = try createAggregate(
            outputUID: output.readString(kAudioDevicePropertyDeviceUID),
            tapUID: description.uuid.uuidString)
        try waitUntilReady(resources.aggregateID)
        let readyAfter = ContinuousClock.now - createdAt

        let sampleRate = try resources.aggregateID.read(kAudioDevicePropertyNominalSampleRate, initial: Float64(0))
        guard sampleRate > 0 else { throw AudioError.deviceNotReady }
        do {
            try resources.aggregateID.write(kAudioDevicePropertyBufferFrameSize, Self.bufferFrames)
        } catch {
            // Not fatal: the sound is only delayed a little more.
            Logger.audio.error("Buffer size not set: \(error.localizedDescription, privacy: .public)")
        }
        guard let kernel = GainKernelCreate(sampleRate, format.mChannelsPerFrame) else {
            throw AudioError.outOfMemory
        }
        resources.kernel = kernel
        try checkStatus(
            AudioDeviceCreateIOProcID(resources.aggregateID, GainKernelIOProc, UnsafeMutableRawPointer(kernel), &resources.ioProcID),
            "create IOProc")

        let bufferFrames = try resources.aggregateID.read(kAudioDevicePropertyBufferFrameSize, initial: UInt32(0))
        Logger.audio.notice("""
            Tap prepared: app=\(self.name, privacy: .public) mutes=\(muteBehavior != .unmuted) \
            processes=\(self.processes.count) tapRate=\(format.mSampleRate) tapChannels=\(format.mChannelsPerFrame) \
            deviceRate=\(sampleRate) bufferFrames=\(bufferFrames) \
            aggregateReadyAfter=\(readyAfter.description, privacy: .public)
            """)
    }

    func setGain(_ gain: Float) {
        guard let kernel = player.kernel else { return }
        GainKernelSetTargetGain(kernel, gain)
    }

    /// Fades our sound out or back in. The app itself stays muted.
    func setAudible(_ audible: Bool, fadeSeconds: Double) {
        guard phase == .controlling, let kernel = player.kernel else { return }
        if !audible { fadeOutSeconds = fadeSeconds }
        GainKernelSetFadeSeconds(kernel, fadeSeconds)
        GainKernelSetOutputEnabled(kernel, audible)
    }

    /// Takes over the sound once the app's sound really reaches us, which proves that access is
    /// granted. A new tap is silent at first (about 140 ms), so muting the app earlier makes a hole.
    /// `immediately` does not wait: the first moments of sound are lost, but not played too loud.
    /// Returns the resulting phase.
    func takeOverIfReady(immediately: Bool, fadeSeconds: Double) async throws -> Phase {
        guard phase == .waitingForSignal, let kernel = player.kernel else { return phase }
        guard immediately || hasSignal(kernel) else { return phase }

        phase = .controlling
        do {
            // The system silences the app 11-21 ms after the command, and we cannot make it exact.
            // Our fade-in (normally 8 ms) starts together with the command: later makes a hole in the sound,
            // and much earlier makes the sound double.
            GainKernelSetFadeSeconds(kernel, fadeSeconds)
            GainKernelSetOutputEnabled(kernel, true)
            let commandedAt = ContinuousClock.now
            try muter.startDevice()
            let muteCall = ContinuousClock.now - commandedAt
            let stats = GainKernelGetStats(kernel)
            Logger.audio.notice("""
                Controlling \(self.name, privacy: .public): muteCall=\(muteCall.description, privacy: .public) \
                callbacks=\(stats.callbackCount) signalCallbacks=\(stats.signalCallbackCount)
                """)
            if immediately { return phase }
            // Never leave the user in silence: if muting also cut the sound off from us, undo it.
            await wait(upTo: .milliseconds(300)) {
                GainKernelGetStats(kernel).signalCallbackCount > stats.signalCallbackCount + 3
            }
            let after = GainKernelGetStats(kernel)
            if after.signalCallbackCount == stats.signalCallbackCount, !Task.isCancelled, isAppPlaying() {
                throw AudioError.soundLostAfterMuting
            }
        } catch {
            Logger.audio.error("Takeover failed: \(error.localizedDescription, privacy: .public)")
            muter.destroy()
            GainKernelSetOutputEnabled(kernel, false)
            throw error
        }
        return phase
    }

    private func hasSignal(_ kernel: OpaquePointer) -> Bool {
        GainKernelGetStats(kernel).signalCallbackCount >= signalsAtStart + 3
    }

    // MARK: Standing by

    /// Builds everything, but runs nothing.
    func prepare() throws {
        do {
            try prepare(player, muteBehavior: .unmuted)
            try prepare(muter, muteBehavior: .mutedWhenTapped)
        } catch {
            Logger.audio.error("Tap failed: \(error.localizedDescription, privacy: .public)")
            destroyAll()
            throw error
        }
    }

    /// Stops without removing anything. Call when the app no longer plays.
    func standBy() async {
        guard player.kernel != nil else { return }
        if phase == .controlling {
            setAudible(false, fadeSeconds: 0.008)
            try? await Task.sleep(for: .milliseconds(40))
            muter.stopDevice()
            phase = .waitingForSignal
        }
        player.stopDevice()
        logStats("Tap stands by")
    }

    /// From standing by straight to controlling.
    func resume(gain: Float, fadeSeconds: Double) async throws {
        guard let kernel = player.kernel, let muterProc = muter.ioProcID else { throw AudioError.deviceNotReady }
        let startedAt = ContinuousClock.now
        signalsAtStart = GainKernelGetStats(kernel).signalCallbackCount
        GainKernelSetTargetGain(kernel, gain)
        GainKernelSetFadeSeconds(kernel, fadeSeconds)
        GainKernelSetOutputEnabled(kernel, true)
        phase = .controlling
        // Both at the same time: one after the other takes 50 ms longer.
        let muterID = muter.aggregateID
        let muting = Task.detached {
            try checkStatus(AudioDeviceStart(muterID, muterProc), "start device")
            return ContinuousClock.now - startedAt
        }
        let started = Result { try player.startDevice() }
        let mutedAfter = try await muting.value
        try started.get()
        Logger.audio.notice("""
            Resumed \(self.name, privacy: .public): muted=\(mutedAfter.description, privacy: .public) \
            started=\((ContinuousClock.now - startedAt).description, privacy: .public)
            """)
    }

    /// From standing by to listening only: the app keeps playing by itself.
    /// We silenced the app first, and its sound never reached us. It plays by itself again, and we listen.
    func giveBack() {
        guard phase == .controlling, let kernel = player.kernel else { return }
        GainKernelSetOutputEnabled(kernel, false)
        muter.stopDevice()
        phase = .waitingForSignal
        Logger.audio.notice("Gave back \(self.name, privacy: .public): no sound after silencing it first")
    }

    func resumeListening(gain: Float) throws {
        guard let kernel = player.kernel else { throw AudioError.deviceNotReady }
        signalsAtStart = GainKernelGetStats(kernel).signalCallbackCount
        GainKernelSetTargetGain(kernel, gain)
        try player.startDevice()
    }

    func measureFirstSound() async {
        guard phase == .controlling, let kernel = player.kernel else { return }
        signalsAtStart = GainKernelGetStats(kernel).signalCallbackCount
        await logFirstSound()
    }

    /// Waits for it no longer than a second.
    func logFirstSound() async {
        guard let kernel = player.kernel else { return }
        let startedAt = ContinuousClock.now
        await wait(upTo: .seconds(1)) { hasSignal(kernel) }
        Logger.audio.notice("""
            First sound of \(self.name, privacy: .public): heard=\(self.hasSignal(kernel)) \
            after=\((ContinuousClock.now - startedAt).description, privacy: .public)
            """)
    }

    private func wait(upTo limit: Duration, until condition: () -> Bool) async {
        let start = ContinuousClock.now
        while !condition(), !Task.isCancelled, ContinuousClock.now - start < limit {
            try? await Task.sleep(for: .milliseconds(2))
        }
    }

    func isAppPlaying() -> Bool {
        processes.contains {
            (try? $0.read(kAudioProcessPropertyIsRunningOutput, initial: UInt32(0))) == 1
        }
    }

    /// Grows while the app really makes sound, whatever its volume in Aeolian.
    func signalCount() -> UInt64 {
        player.kernel.map { GainKernelGetStats($0).signalCallbackCount } ?? 0
    }

    /// How loud the app was in each band since the last call, before our volume. See `GainKernelTakeBands`.
    func takeBands() -> [Float] {
        guard let kernel = player.kernel else { return [] }
        return [Float](unsafeUninitializedCapacity: Int(GainKernelBandCount)) { buffer, count in
            GainKernelTakeBands(kernel, buffer.baseAddress!)
            count = Int(GainKernelBandCount)
        }
    }

    func isAppUsingMicrophone() -> Bool {
        processes.contains {
            (try? $0.read(kAudioProcessPropertyIsRunningInput, initial: UInt32(0))) == 1
        }
    }

    /// Glides back to 100%, hands the sound back to the app, then removes everything we created.
    /// When another tap has already replaced us, we just fade out.
    func stop(isReplaced: Bool = false) async {
        if let kernel = player.kernel, phase == .controlling {
            if !isReplaced {
                // A ramp takes 25 ms. The rest is a margin for buffers already on their way.
                GainKernelSetTargetGain(kernel, 1)
                try? await Task.sleep(for: .milliseconds(60))
            }
            // Our fade-out and the app's return happen together.
            GainKernelSetOutputEnabled(kernel, false)
            muter.stopDevice()
            // A fade that has already begun must end before the device goes away.
            try? await Task.sleep(for: .seconds(fadeOutSeconds) + .milliseconds(50))
        }
        logStats("Tap stopped")
        destroyAll()
    }

    private func destroyAll() {
        // First of all the app must become audible again.
        muter.destroy()
        player.destroy()
    }

    private func createAggregate(outputUID: String, tapUID: String) throws -> AudioObjectID {
        let composition: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Aeolian",
            kAudioAggregateDeviceUIDKey: "io.github.xiodet.aeolian.\(UUID().uuidString)",
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: false,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapUIDKey: tapUID,
                kAudioSubTapDriftCompensationKey: true,
            ]],
        ]
        var aggregateID = AudioObjectID.unknown
        try checkStatus(
            AudioHardwareCreateAggregateDevice(composition as CFDictionary, &aggregateID),
            "create aggregate device")
        return aggregateID
    }

    /// The system assembles an aggregate device in the background, so its streams may appear late.
    private func waitUntilReady(_ aggregateID: AudioObjectID) throws {
        let deadline = ContinuousClock.now + .seconds(2)
        while ContinuousClock.now < deadline {
            let inputs = try? aggregateID.readObjectIDs(
                kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput)
            let outputs = try? aggregateID.readObjectIDs(
                kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeOutput)
            if inputs?.isEmpty == false, outputs?.isEmpty == false { return }
            usleep(5_000)
        }
        throw AudioError.deviceNotReady
    }

    private func logStats(_ event: String) {
        guard let kernel = player.kernel else { return }
        let stats = GainKernelGetStats(kernel)
        let minMs = Double(AudioConvertHostTimeToNanos(stats.minLatencyTicks)) / 1_000_000
        let maxMs = Double(AudioConvertHostTimeToNanos(stats.maxLatencyTicks)) / 1_000_000
        Logger.audio.notice("""
            \(event, privacy: .public): app=\(self.name, privacy: .public) callbacks=\(stats.callbackCount) frames=\(stats.framesPerCallback) \
            signalCallbacks=\(stats.signalCallbackCount) captureToPlaybackMs=\(minMs)...\(maxMs)
            """)
    }
}
