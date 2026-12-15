import Testing

struct AccessNoticeTests {
    /// 2026-12-12 23:59: Discord was silent in a call, and Aeolian claimed to have no access.
    @Test func aSilentAppIsNoProofThatAccessIsGone() {
        let notice = AccessNotice.notice(isConfirmed: false, hadAccess: true, unheard: ["Discord"])
        #expect(notice == .unheard(app: "Discord"))
    }

    @Test func nothingToSayOnceAnySoundWasHeard() {
        #expect(AccessNotice.notice(isConfirmed: true, hadAccess: true, unheard: ["Discord"]) == nil)
        #expect(AccessNotice.notice(isConfirmed: true, hadAccess: false, unheard: ["Discord"]) == nil)
    }

    @Test func nothingToSayWhileNothingPlays() {
        #expect(AccessNotice.notice(isConfirmed: false, hadAccess: false, unheard: []) == nil)
    }

    @Test func accessIsAskedForOnTheFirstLaunch() {
        #expect(AccessNotice.notice(isConfirmed: false, hadAccess: false, unheard: ["Music"]) == .needed)
    }
}
