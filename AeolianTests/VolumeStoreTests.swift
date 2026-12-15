import Foundation
import Testing

struct VolumeStoreTests {
    /// Real UserDefaults, but in a separate domain that is removed afterwards.
    private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
        let name = "io.github.xiodet.aeolian.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        try body(defaults)
    }

    @Test func volumesSurviveARelaunch() throws {
        try withDefaults { defaults in
            let volumes = ["com.apple.Music": AppVolume(level: 0.3), "com.hnc.Discord": AppVolume(level: 0.8, isMuted: true)]
            VolumeStore(defaults: defaults).save(volumes)
            #expect(VolumeStore(defaults: defaults).load() == volumes)
        }
    }

    @Test func returningToFullVolumeForgetsTheApp() throws {
        try withDefaults { defaults in
            let store = VolumeStore(defaults: defaults)
            store.save(["com.apple.Music": AppVolume(level: 0.3)])
            store.save(["com.apple.Music": AppVolume()])
            #expect(store.load().isEmpty)
        }
    }

    @Test func damagedDataMeansDefaults() throws {
        try withDefaults { defaults in
            defaults.set(Data("not json".utf8), forKey: "appVolumes")
            #expect(VolumeStore(defaults: defaults).load().isEmpty)
        }
    }

    @Test func muteKeepsTheLevel() {
        var volume = AppVolume(level: 0.4)
        volume.isMuted = true
        #expect(volume.gain == 0)
        volume.isMuted = false
        #expect(volume.gain == 0.4)
    }

    @Test func sliderStandsAtZeroWhileMutedAndReturns() {
        var volume = AppVolume(level: 0.4, isMuted: true)
        #expect(volume.slider == 0)
        volume.slider = 0
        volume.isMuted = false
        #expect(volume.slider == 0.4)
    }

    @Test func movingTheSliderUpUnmutes() {
        var volume = AppVolume(level: 0.4, isMuted: true)
        volume.slider = 0.2
        #expect(volume == AppVolume(level: 0.2, isMuted: false))
    }

    @Test func zeroIsSilentLikeMute() {
        #expect(AppVolume(level: 0).isSilent)
        #expect(AppVolume(level: 0.4, isMuted: true).isSilent)
        #expect(!AppVolume(level: 0.01).isSilent)
    }

    @Test func soundReturnsToWhereTheSliderWasBeforeZero() {
        var volume = AppVolume(level: 0.6)
        volume.sliderHeld(true)
        for value: Float in [0.4, 0.1, 0.01, 0] { volume.slider = value }
        volume.sliderHeld(false)
        #expect(volume.isSilent)
        volume.toggleSound()
        #expect(volume == AppVolume(level: 0.6))
    }

    @Test func soundTurnsOnEvenWithNoLevelToReturnTo() {
        var volume = AppVolume(level: 0)
        volume.toggleSound()
        #expect(volume.gain == AppVolume.quietLevel)
    }

    @Test func fullVolumeIsForgottenAfterADragToo() throws {
        try withDefaults { defaults in
            var volume = AppVolume(level: 0.3)
            volume.sliderHeld(true)
            volume.slider = 1
            volume.sliderHeld(false)
            let store = VolumeStore(defaults: defaults)
            store.save(["com.apple.Music": volume])
            #expect(store.load().isEmpty)
        }
    }

    /// Volumes saved by earlier versions know nothing about the newer fields.
    @Test func volumesOfEarlierVersionsAreRead() throws {
        try withDefaults { defaults in
            defaults.set(Data(#"{"com.apple.Music":{"level":0.5,"isMuted":false}}"#.utf8), forKey: "appVolumes")
            #expect(VolumeStore(defaults: defaults).load() == ["com.apple.Music": AppVolume(level: 0.5)])
        }
    }

    @Test func pinsSurviveARelaunch() throws {
        try withDefaults { defaults in
            #expect(VolumeStore(defaults: defaults).pins.isEmpty)
            VolumeStore(defaults: defaults).pins = ["com.hnc.Discord", "com.apple.Music"]
            #expect(VolumeStore(defaults: defaults).pins == ["com.hnc.Discord", "com.apple.Music"])
        }
    }
}
