import Testing

struct NotificationRoutingTests {
    let devices: [(id: UInt32, uid: String)] = [(id: 10, uid: "speakers"), (id: 20, uid: "airpods")]

    @Test func byDefaultSoundsFollowTheSoundOutput() {
        #expect(NotificationRouting.target(chosenUID: nil, present: devices, mainOutput: 20) == 20)
        #expect(NotificationRouting.target(chosenUID: nil, present: devices, mainOutput: 10) == 10)
    }

    @Test func chosenDeviceHoldsWhateverTheSoundOutput() {
        #expect(NotificationRouting.target(chosenUID: "speakers", present: devices, mainOutput: 20) == 10)
    }

    @Test func goneDeviceGivesWayAndComesBack() {
        let withoutSpeakers = devices.filter { $0.uid != "speakers" }
        #expect(NotificationRouting.target(chosenUID: "speakers", present: withoutSpeakers, mainOutput: 20) == 20)
        #expect(NotificationRouting.target(chosenUID: "speakers", present: devices, mainOutput: 20) == 10)
    }

    @Test func muteButtonSilencesAndReturnsTheEarlierLevel() {
        #expect(NotificationRouting.afterMuteButton(current: 60, before: nil) == 0)
        #expect(NotificationRouting.afterMuteButton(current: 0, before: 60) == 60)
        #expect(NotificationRouting.afterMuteButton(current: 0, before: nil) == 25)
    }
}
