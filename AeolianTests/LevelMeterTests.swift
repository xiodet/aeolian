import Foundation
import Testing

/// The arithmetic of the level bars. How they look is checked by eye.
struct LevelMeterTests {
    @Test func silenceIsADot() {
        #expect(LevelMeter.decibels(ofPeak: 0) == -.infinity)
        #expect(LevelMeter.decibels(ofPeak: .nan) == -.infinity)
        #expect(LevelMeter.fraction(decibels: -.infinity, reference: -10) == 0)
        #expect(LevelMeter.fraction(decibels: -65, reference: LevelMeter.lowestReference) == 0)
    }

    @Test func barIsHalfHighAtTheUsualLevel() {
        #expect(LevelMeter.fraction(decibels: -20, reference: -20) == 0.5)
        #expect(LevelMeter.fraction(decibels: -20 + LevelMeter.rangeDecibels / 2, reference: -20) == 1)
        #expect(LevelMeter.fraction(decibels: -20 - LevelMeter.rangeDecibels / 2, reference: -20) == 0)
        // Quiet treble moves as much as loud bass.
        #expect(LevelMeter.fraction(decibels: -36, reference: -30) == LevelMeter.fraction(decibels: -16, reference: -10))
    }

    @Test func usualLevelFollowsTheMusicSlowlyAndIgnoresSilence() {
        let soon = LevelMeter.reference(-30, decibels: -10, seconds: 0.033)
        #expect(soon > -30 && soon < -29)
        var reference = -30.0
        for _ in 0..<600 { reference = LevelMeter.reference(reference, decibels: -10, seconds: 0.033) }
        #expect(abs(reference - -10) < 0.1)
        #expect(LevelMeter.reference(-10, decibels: -.infinity, seconds: 5) == -10)
        #expect(LevelMeter.reference(-40, decibels: -90, seconds: 60) == -40)
        #expect(LevelMeter.reference(-49, decibels: -58, seconds: 60) == LevelMeter.lowestReference)
    }

    @Test func barRisesFasterThanItFalls() {
        let up = LevelMeter.next(shown: 0, target: 1, seconds: 0.033)
        let down = 1 - LevelMeter.next(shown: 1, target: 0, seconds: 0.033)
        #expect(up > 0.3)
        #expect(down > 0 && down < up / 2)
    }

    @Test func barSettlesAndDropsToADot() {
        var shown = 0.0
        for _ in 0..<60 { shown = LevelMeter.next(shown: shown, target: 1, seconds: 0.033) }
        #expect(shown > 0.99)
        for _ in 0..<90 { shown = LevelMeter.next(shown: shown, target: 0, seconds: 0.033) }
        #expect(shown == 0)
    }
}
