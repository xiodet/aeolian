import Testing

struct MicrophoneChoiceTests {
    @Test func withoutAChoiceAeolianOnlyWatches() {
        #expect(MicrophoneChoice.verdict(hasChoice: false, isChosenCurrent: false, isChosenPresent: false, secondsSinceCurrentConnected: 1, secondsSinceChosenConnected: nil) == .keep)
    }

    @Test func headphonesThatHaveJustConnectedGiveTheChosenMicrophoneBack() {
        #expect(MicrophoneChoice.verdict(hasChoice: true, isChosenCurrent: false, isChosenPresent: true, secondsSinceCurrentConnected: 1, secondsSinceChosenConnected: nil) == .restoreChosen)
    }

    @Test func choiceMadeElsewhereLaterBecomesTheNewChoice() {
        #expect(MicrophoneChoice.verdict(hasChoice: true, isChosenCurrent: false, isChosenPresent: true, secondsSinceCurrentConnected: 60, secondsSinceChosenConnected: nil) == .adoptAsChoice)
        // Present since Aeolian started.
        #expect(MicrophoneChoice.verdict(hasChoice: true, isChosenCurrent: false, isChosenPresent: true, secondsSinceCurrentConnected: nil, secondsSinceChosenConnected: nil) == .adoptAsChoice)
    }

    @Test func goneChoiceIsKeptForItsReturn() {
        // For example with the lid closed.
        #expect(MicrophoneChoice.verdict(hasChoice: true, isChosenCurrent: false, isChosenPresent: false, secondsSinceCurrentConnected: 1, secondsSinceChosenConnected: nil) == .keep)
        #expect(MicrophoneChoice.verdict(hasChoice: true, isChosenCurrent: false, isChosenPresent: false, secondsSinceCurrentConnected: 60, secondsSinceChosenConnected: nil) == .keep)
    }

    @Test func chosenMicrophoneInUseNeedsNothing() {
        #expect(MicrophoneChoice.verdict(hasChoice: true, isChosenCurrent: true, isChosenPresent: true, secondsSinceCurrentConnected: 1, secondsSinceChosenConnected: nil) == .keep)
    }

    @Test func chosenMicrophoneThatComesBackIsUsedAgain() {
        // The lid was open again, while the headphones have been connected for a while.
        #expect(MicrophoneChoice.verdict(hasChoice: true, isChosenCurrent: false, isChosenPresent: true, secondsSinceCurrentConnected: 600, secondsSinceChosenConnected: 1) == .restoreChosen)
    }

    @Test func atLaunchTheChoiceIsRestored() {
        #expect(MicrophoneChoice.verdict(hasChoice: true, isChosenCurrent: false, isChosenPresent: true, secondsSinceCurrentConnected: nil, secondsSinceChosenConnected: nil, isStarting: true) == .restoreChosen)
    }
}
