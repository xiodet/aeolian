import Testing

struct VolumeKeyTests {
    private func press(_ kind: VolumeKey.Kind, _ modifiers: VolumeKey.Modifiers = []) throws -> VolumeKey {
        try #require(VolumeKey(data: kind.rawValue << 16 | 0xA00, modifiers: modifiers))
    }

    @Test func readsTheKeyAndItsState() throws {
        let held = try #require(VolumeKey(data: 0x00010A01))
        #expect(held.kind == .down && held.isPressed && held.isRepeat)
        let released = try #require(VolumeKey(data: 0x00070B00))
        #expect(released.kind == .mute && !released.isPressed)
    }

    /// 2 is brightness up, 16 is play: they must reach macOS untouched.
    @Test(arguments: [2, 3, 16, 17, 18]) func otherKeysAreNotVolume(code: Int) {
        #expect(VolumeKey(data: code << 16 | 0xA00) == nil)
    }

    @Test func keysBelongToMacOSUnlessItPlaysElsewhere() throws {
        let key = try press(.up)
        #expect(key.isOurs(isSystemElsewhere: true, canSetVolume: true))
        #expect(!key.isOurs(isSystemElsewhere: false, canSetVolume: true))
        #expect(!key.isOurs(isSystemElsewhere: true, canSetVolume: false))
    }

    @Test func shortcutsOfMacOSKeepWorking() throws {
        func isOurs(_ modifiers: VolumeKey.Modifiers) throws -> Bool {
            try press(.up, modifiers).isOurs(isSystemElsewhere: true, canSetVolume: true)
        }
        #expect(try !isOurs(.option))
        #expect(try !isOurs(.commandOrControl))
        #expect(try isOurs(.shift))
        #expect(try isOurs([.shift, .option]))
    }

    @Test func sixteenPressesGoFromSilenceToFullAndBack() throws {
        var volume: Float = 0
        for _ in 0..<15 { volume = try press(.up).volume(after: volume) }
        #expect(volume < 1)
        volume = try press(.up).volume(after: volume)
        #expect(volume == 1)
        for _ in 0..<16 { volume = try press(.down).volume(after: volume) }
        #expect(volume == 0)
    }

    @Test func smallStepsAreAQuarterOfAStep() throws {
        let small = try press(.up, [.shift, .option]).volume(after: 0.5)
        #expect(small == 0.5 + 1.0 / 64)
    }

    @Test func stepsGoToTheNextMark() throws {
        #expect(try press(.up).volume(after: 0.52) == 0.5625)
        #expect(try press(.down).volume(after: 0.52) == 0.5)
    }

    /// Devices answer with a slightly different number than was set.
    @Test func roundingByTheDeviceDoesNotSwallowAPress() throws {
        #expect(try press(.up).volume(after: 0.4995) == 0.5625)
        #expect(try press(.down).volume(after: 0.5005) == 0.4375)
    }

    @Test func volumeStaysWithinLimits() throws {
        #expect(try press(.up).volume(after: 1) == 1)
        #expect(try press(.down).volume(after: 0) == 0)
    }
}
