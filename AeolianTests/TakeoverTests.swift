import Testing

struct TakeoverTests {
    @Test func fullVolumeAppIsHeardFirst() {
        #expect(!Takeover.silencesFirst(gain: 1, isSwitchingOutput: false, accessConfirmed: true, hadAccessBefore: true))
    }

    @Test func quieterAppIsSilencedFirstOnceAccessIsConfirmed() {
        #expect(Takeover.silencesFirst(gain: 0.3, isSwitchingOutput: false, accessConfirmed: true, hadAccessBefore: false))
        #expect(Takeover.silencesFirst(gain: 0, isSwitchingOutput: false, accessConfirmed: true, hadAccessBefore: false))
    }

    @Test func afterLaunchOnlyIfThereWasAccessBefore() {
        #expect(Takeover.silencesFirst(gain: 0.3, isSwitchingOutput: false, accessConfirmed: false, hadAccessBefore: true))
        #expect(!Takeover.silencesFirst(gain: 0.3, isSwitchingOutput: false, accessConfirmed: false, hadAccessBefore: false))
    }

    /// Between two devices the app is not audible itself, but that needs confirmed access.
    @Test func switchingOutputNeedsConfirmedAccess() {
        #expect(Takeover.silencesFirst(gain: 1, isSwitchingOutput: true, accessConfirmed: true, hadAccessBefore: false))
        #expect(!Takeover.silencesFirst(gain: 1, isSwitchingOutput: true, accessConfirmed: false, hadAccessBefore: true))
    }
}
