import CoreAudio
import Foundation
import Testing

/// Checks the volume arithmetic on real sample buffers.
/// It proves nothing about sound on a real device: that is checked by ear.
/// One after another: whether bands are measured is one switch for all kernels.
@Suite(.serialized)
struct GainKernelTests {
    private let sampleRate = 48_000.0

    /// Runs one callback over non-interleaved or interleaved buffers and returns the output buffers.
    private func process(
        _ kernel: OpaquePointer,
        input: [(channels: UInt32, samples: [Float])],
        output: [(channels: UInt32, frames: Int)]
    ) -> [[Float]] {
        let inputList = AudioBufferList.allocate(maximumBuffers: input.count)
        let outputList = AudioBufferList.allocate(maximumBuffers: output.count)
        defer {
            for buffer in inputList { buffer.mData?.deallocate() }
            for buffer in outputList { buffer.mData?.deallocate() }
            free(inputList.unsafeMutablePointer)
            free(outputList.unsafeMutablePointer)
        }
        for (index, buffer) in input.enumerated() {
            inputList[index] = makeBuffer(channels: buffer.channels, samples: buffer.samples)
        }
        for (index, buffer) in output.enumerated() {
            // Filled with garbage, so samples the kernel forgets to write are noticed.
            let garbage = [Float](repeating: 99, count: buffer.frames * Int(buffer.channels))
            outputList[index] = makeBuffer(channels: buffer.channels, samples: garbage)
        }

        GainKernelProcess(kernel, inputList.unsafePointer, outputList.unsafeMutablePointer)

        return outputList.map { buffer in
            let count = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
            return Array(UnsafeBufferPointer(start: buffer.mData?.assumingMemoryBound(to: Float.self), count: count))
        }
    }

    private func makeBuffer(channels: UInt32, samples: [Float]) -> AudioBuffer {
        let pointer = UnsafeMutablePointer<Float>.allocate(capacity: samples.count)
        pointer.initialize(from: samples, count: samples.count)
        return AudioBuffer(
            mNumberChannels: channels,
            mDataByteSize: UInt32(samples.count * MemoryLayout<Float>.size),
            mData: pointer)
    }

    /// An enabled kernel has already faded in at 100%, and only then starts moving to `gain`.
    private func makeKernel(gain: Float, enabled: Bool = true) throws -> OpaquePointer {
        GainKernelSetMeasuringBands(true)
        let kernel = try #require(GainKernelCreate(sampleRate, 2))
        GainKernelSetOutputEnabled(kernel, enabled)
        if enabled {
            _ = process(kernel, input: [(2, [Float](repeating: 1, count: 2 * 2400))], output: [(2, 2400)])
        }
        GainKernelSetTargetGain(kernel, gain)
        return kernel
    }

    @Test func fadeLengthCanBeChosen() throws {
        let kernel = try makeKernel(gain: 1, enabled: false)
        defer { GainKernelDestroy(kernel) }
        GainKernelSetFadeSeconds(kernel, 0.1)
        GainKernelSetOutputEnabled(kernel, true)
        // 100 ms is 4800 frames, so after 2400 the sound is halfway there.
        let half = process(kernel, input: [(2, [Float](repeating: 1, count: 4800))], output: [(2, 2400)])
        #expect(abs(half[0][4798] - 0.5) < 0.01)
        let rest = process(kernel, input: [(2, [Float](repeating: 1, count: 4802))], output: [(2, 2401)])
        #expect(abs(rest[0][4800] - 1) < 0.001)
    }

    @Test func fadeInWaitsForTheSound() throws {
        let kernel = try makeKernel(gain: 1, enabled: false)
        defer { GainKernelDestroy(kernel) }
        GainKernelSetOutputEnabled(kernel, true)
        // 140 ms of silence, as a new tap delivers, and then sudden sound.
        for _ in 0..<52 {
            _ = process(kernel, input: [(2, [Float](repeating: 0, count: 256))], output: [(2, 128)])
        }
        let out = process(kernel, input: [(2, [Float](repeating: 1, count: 1024))], output: [(2, 512)])
        let left = stride(from: 0, to: 1024, by: 2).map { out[0][$0] }
        #expect(left[0] < 0.01)
        #expect(zip(left, left.dropFirst()).allSatisfy { abs($1 - $0) < 0.01 })
        #expect(left.last == 1)
    }

    @Test func takingOverAndGivingBackNeverJumps() throws {
        let kernel = try makeKernel(gain: 1, enabled: false)
        defer { GainKernelDestroy(kernel) }
        let ones = [Float](repeating: 1, count: 2 * 512)
        var left: [Float] = []
        for enabled in [false, true, true, true, true, false, false, false, false] {
            GainKernelSetOutputEnabled(kernel, enabled)
            let out = process(kernel, input: [(2, ones)], output: [(2, 512)])
            left += stride(from: 0, to: 1024, by: 2).map { out[0][$0] }
        }

        // 0 → 1 takes 8 ms here: 384 frames.
        let largestAllowedStep: Float = 1.0 / 384 + 1e-5
        for (previous, next) in zip([0] + left, left) {
            #expect(abs(next - previous) <= largestAllowedStep)
        }
        #expect(left[5 * 512 - 1] == 1)
        #expect(left.last == 0)
    }

    @Test func gainGlidesToTargetWithoutJumps() throws {
        let kernel = try makeKernel(gain: 0.5)
        defer { GainKernelDestroy(kernel) }

        // A constant signal of 1 makes the output equal to the gain itself.
        var left: [Float] = []
        for _ in 0..<4 {
            let out = process(kernel, input: [(2, [Float](repeating: 1, count: 1024))], output: [(2, 512)])
            left += stride(from: 0, to: 1024, by: 2).map { out[0][$0] }
        }

        // 1 → 0 takes 25 ms, so no single step may exceed 1 / (0.025 * 48000), also between buffers.
        let largestAllowedStep: Float = 1.0 / 1200 + 1e-5
        for (previous, next) in zip([1] + left, left) {
            #expect(previous >= next)
            #expect(previous - next <= largestAllowedStep)
        }
        // Half of the range takes half of the time: 600 frames.
        #expect(left[500] > 0.5)
        #expect(left[610] == 0.5)
        #expect(left.last == 0.5)
    }

    @Test func muteReachesExactSilence() throws {
        let kernel = try makeKernel(gain: 0)
        defer { GainKernelDestroy(kernel) }
        let loud = [Float](repeating: 0.8, count: 2 * 2400)
        _ = process(kernel, input: [(2, loud)], output: [(2, 2400)])
        let out = process(kernel, input: [(2, loud)], output: [(2, 2400)])
        #expect(out[0].allSatisfy { $0 == 0 })
    }

    @Test func fullVolumeKeepsSamplesUnchanged() throws {
        let kernel = try makeKernel(gain: 1)
        defer { GainKernelDestroy(kernel) }
        let samples: [Float] = [0.1, -0.2, 0.3, -0.4, 0.5, -0.6]
        #expect(process(kernel, input: [(2, samples)], output: [(2, 3)]) == [samples])
    }

    @Test(arguments: [(Float(5), Float(1)), (-1, 0), (.nan, 0)])
    func gainStaysBetweenZeroAndOne(requested: Float, expected: Float) throws {
        let kernel = try makeKernel(gain: requested)
        defer { GainKernelDestroy(kernel) }
        let ones = [Float](repeating: 1, count: 2 * 2400)
        let out = process(kernel, input: [(2, ones)], output: [(2, 2400)])
        #expect(out[0].last == expected)
    }

    @Test func deviceInputIsIgnoredAndOnlyTheTapIsPlayed() throws {
        let kernel = try makeKernel(gain: 1)
        defer { GainKernelDestroy(kernel) }
        // A headset's microphone comes first, then the stereo tap. The output is two mono buffers.
        let out = process(
            kernel,
            input: [(1, [9, 9]), (2, [0.1, 0.2, 0.3, 0.4])],
            output: [(1, 2), (1, 2)])
        #expect(out == [[0.1, 0.3], [0.2, 0.4]])
    }

    @Test func extraOutputChannelsAreSilentAndMonoIsMixed() throws {
        let kernel = try makeKernel(gain: 1)
        defer { GainKernelDestroy(kernel) }
        let four = process(kernel, input: [(2, [0.5, 0.25])], output: [(4, 1)])
        #expect(four == [[0.5, 0.25, 0, 0]])
        let mono = process(kernel, input: [(2, [0.5, 0.25])], output: [(1, 1)])
        #expect(mono == [[0.375]])
    }

    @Test func whileDisabledItOnlyWatchesForASignal() throws {
        let kernel = try makeKernel(gain: 0.5, enabled: false)
        defer { GainKernelDestroy(kernel) }

        _ = process(kernel, input: [(2, [0, 0, 0, 0])], output: [(2, 2)])
        #expect(GainKernelGetStats(kernel).signalCallbackCount == 0)

        let out = process(kernel, input: [(2, [0, 0, 0, 0.01])], output: [(2, 2)])
        #expect(GainKernelGetStats(kernel).signalCallbackCount == 1)
        #expect(out == [[0, 0, 0, 0]])
    }

    @Test func bandsAreNotMeasuredWhileNobodyLooks() throws {
        let kernel = try makeKernel(gain: 1)
        defer { GainKernelDestroy(kernel); GainKernelSetMeasuringBands(true) }
        GainKernelSetMeasuringBands(false)
        _ = takeBands(kernel)
        _ = process(kernel, input: [(2, sine(hertz: 60, frames: 4800))], output: [(2, 4800)])
        #expect(takeBands(kernel) == [0, 0, 0, 0])
    }

    private func takeBands(_ kernel: OpaquePointer) -> [Float] {
        var bands = [Float](repeating: -1, count: Int(GainKernelBandCount))
        GainKernelTakeBands(kernel, &bands)
        return bands
    }

    private func sine(hertz: Double, frames: Int, amplitude: Float = 0.5) -> [Float] {
        (0..<frames).flatMap { frame in
            let sample = amplitude * Float(sin(2 * Double.pi * hertz * Double(frame) / sampleRate))
            return [sample, sample]
        }
    }

    @Test(arguments: [(60.0, 0), (550.0, 1), (2000.0, 2), (12000.0, 3)])
    func eachSoundLandsMostlyInItsOwnBand(hertz: Double, band: Int) throws {
        let kernel = try makeKernel(gain: 0.25)
        defer { GainKernelDestroy(kernel) }
        // The filters need a moment to settle, like any filter.
        _ = process(kernel, input: [(2, sine(hertz: hertz, frames: 4800))], output: [(2, 4800)])
        _ = takeBands(kernel)

        _ = process(kernel, input: [(2, sine(hertz: hertz, frames: 4800))], output: [(2, 4800)])
        let bands = takeBands(kernel)
        #expect(bands.firstIndex(of: bands.max()!) == band)
    }

    @Test func bandsAreMeasuredBeforeOurGainAndResetWhenTaken() throws {
        let quiet = try makeKernel(gain: 0.1)
        let loud = try makeKernel(gain: 1)
        defer { GainKernelDestroy(quiet); GainKernelDestroy(loud) }
        for kernel in [quiet, loud] {
            _ = takeBands(kernel)
            _ = process(kernel, input: [(2, sine(hertz: 60, frames: 4800))], output: [(2, 4800)])
        }
        #expect(takeBands(quiet) == takeBands(loud))
        #expect(takeBands(quiet) == [0, 0, 0, 0])
    }

    @Test func bandsAreMeasuredAlsoWhileTheAppPlaysByItself() throws {
        let kernel = try makeKernel(gain: 0.5, enabled: false)
        defer { GainKernelDestroy(kernel) }

        _ = process(kernel, input: [(2, sine(hertz: 60, frames: 4800))], output: [(2, 4800)])
        #expect(takeBands(kernel)[0] > 0.1)
    }
}
