import Testing

struct OutputChoiceTests {
    /// Recorded in a Discord call: speakers chosen at 14:50:03.696, AirPods back at 14:50:04.260.
    @Test func macOSDoesNotUndoAChoiceMadeInAeolian() {
        let change = OutputChoice.Change(secondsSinceChoiceInAeolian: 0.56, secondsSinceClickOrKey: 0.6)
        #expect(OutputChoice.verdict(on: change) == .hold)
    }

    /// Also recorded: speakers chosen at 14:42:55, macOS took the sound back 19 seconds later.
    @Test func macOSDoesNotUndoTheChoiceLaterEither() {
        let change = OutputChoice.Change(secondsSinceChoiceInAeolian: 19, secondsSinceClickOrKey: 8)
        #expect(OutputChoice.verdict(on: change) == .hold)
    }

    @Test func aClickInControlCenterIsRespected() {
        let change = OutputChoice.Change(secondsSinceChoiceInAeolian: 60, secondsSinceClickOrKey: 0.2)
        #expect(OutputChoice.verdict(on: change) == .follow)
    }

    @Test func justConnectedHeadphonesAreUsed() {
        #expect(OutputChoice.verdict(on: .init(secondsSinceItConnected: 1)) == .follow)
    }

    @Test func soundMovesOnWhenOurDeviceIsGone() {
        #expect(OutputChoice.verdict(on: .init(isOurDevicePresent: false)) == .follow)
    }

    /// AirPods went into the case, the sound moved to the speakers, and then they came back.
    @Test func headphonesComingBackAreUsed() {
        #expect(OutputChoice.verdict(on: .init(isOurDeviceChosen: false)) == .follow)
    }

    @Test func onlyWirelessDevicesAreSuspicious() {
        #expect(OutputChoice.verdict(on: .init(isToWireless: false)) == .follow)
    }
}
