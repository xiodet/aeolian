import AppKit

/// SwiftUI has no "before quit" hook, so we use the classic AppKit one.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let mixer = MixerStore()
    private var hasReplied = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        mixer.start()
    }

    /// Delays quitting until every app's sound is back to normal.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task {
            await mixer.shutDown()
            quit(sender)
        }
        Task {
            // Must not block a restart of the Mac if Core Audio hangs. Once we are gone, macOS
            // removes our taps by itself, and the apps sound normal again.
            try? await Task.sleep(for: .seconds(3))
            quit(sender)
        }
        return .terminateLater
    }

    private func quit(_ sender: NSApplication) {
        guard !hasReplied else { return }
        hasReplied = true
        sender.reply(toApplicationShouldTerminate: true)
    }
}
