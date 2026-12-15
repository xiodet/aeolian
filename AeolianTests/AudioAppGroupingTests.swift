import Testing

/// Paths and bundle ids were recorded on mm's Mac on 2026-12-12 from Core Audio's process list.
struct AudioAppGroupingTests {
    private let chromeHelper = "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Versions/159.0.8154.59/Helpers/Google Chrome Helper (Aperitif).app/Contents/MacOS/Google Chrome Helper (Aperitif)"

    private func process(_ id: UInt32, _ bundleID: String, _ path: String, playing: Bool = false) -> AudioProcess {
        AudioProcess(objectID: id, bundleID: bundleID, executablePath: path, isPlaying: playing)
    }

    @Test func helpersJoinTheirApp() {
        let apps = AudioAppGrouping.apps(from: [
            process(142, "com.google.Chrome", "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"),
            process(144, "com.google.Chrome.helper", chromeHelper),
            process(145, "com.google.Chrome.helper", chromeHelper, playing: true),
            process(147, "com.hnc.Discord.helper.Renderer", "/Applications/Discord.app/Contents/Frameworks/Discord Helper (Renderer).app/Contents/MacOS/Discord Helper (Renderer)"),
            process(148, "com.hnc.Discord.helper", "/Applications/Discord.app/Contents/Frameworks/Discord Helper.app/Contents/MacOS/Discord Helper"),
            process(149, "com.hnc.Discord", "/Applications/Discord.app/Contents/MacOS/Discord"),
        ], safariPath: nil)

        #expect(apps.map(\.path) == ["/Applications/Discord.app", "/Applications/Google Chrome.app"])
        #expect(apps.map { $0.processes.map(\.objectID) } == [[147, 148, 149], [142, 144, 145]])
        // One playing helper is enough for the whole app to count as playing.
        #expect(apps.map(\.isPlaying) == [false, true])
    }

    @Test(arguments: [
        ("com.apple.Music", "/System/Applications/Music.app/Contents/MacOS/Music", "/System/Applications/Music.app"),
        // Parts of macOS are left alone.
        ("com.apple.PowerChime", "/System/Library/CoreServices/PowerChime.app/Contents/MacOS/PowerChime", nil),
        ("com.apple.SiriNCService", "/System/Library/CoreServices/Siri.app/Contents/XPCServices/SiriNCService.xpc/Contents/MacOS/SiriNCService", nil),
    ])
    func appleAppsAreShownButPartsOfSystemAreNot(bundleID: String, path: String, expected: String?) {
        #expect(AudioAppGrouping.appPath(of: process(1, bundleID, path), safariPath: nil) == expected)
    }

    @Test func webKitSoundBelongsToSafari() {
        let gpu = process(165, "com.apple.WebKit.GPU", "/System/Volumes/Preboot/Cryptexes/Incoming/OS/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/com.apple.WebKit.GPU.xpc/Contents/MacOS/com.apple.WebKit.GPU")
        #expect(AudioAppGrouping.appPath(of: gpu, safariPath: "/Applications/Safari.app") == "/Applications/Safari.app")
        #expect(AudioAppGrouping.appPath(of: gpu, safariPath: nil) == nil)
    }

    @Test func systemServicesAreNotApps() {
        let apps = AudioAppGrouping.apps(from: [
            process(129, "com.apple.audiomxd", "/usr/libexec/audiomxd", playing: true),
            process(133, "com.apple.CoreSpeech", "/System/Library/PrivateFrameworks/CoreSpeech.framework/corespeechd"),
            // Core Audio gives no bundle id for some services.
            process(139, "", "/usr/sbin/systemstats"),
        ], safariPath: nil)
        #expect(apps.isEmpty)
    }
}
