/// When we silence an app before its sound has reached us. Pure logic, so it can be tested.
enum Takeover {
    /// Waiting for the sound lets the app play by itself for 0.2-0.4 s. At 100% nobody hears the
    /// difference, but a quieter or muted app would burst out at full volume.
    /// Without access, silencing first would leave the app mute. So before access is confirmed in
    /// this launch, we do it only if we had access last time, and check it right after.
    static func silencesFirst(gain: Float, isSwitchingOutput: Bool, accessConfirmed: Bool, hadAccessBefore: Bool) -> Bool {
        if accessConfirmed { return gain < 1 || isSwitchingOutput }
        return hadAccessBefore && gain < 1
    }
}
