import AppKit
import CoreAudio
import Observation
import os

/// Keeps an up-to-date list of apps that play sound, and of those that did and are still open.
@MainActor
@Observable
final class AudioAppMonitor {
    struct ListedApp: Identifiable {
        /// Path of the app.
        let id: String
        let bundleID: String
        let name: String
        let icon: NSImage
        var isPlaying = false

        /// Playing apps come first.
        static func isBefore(_ a: ListedApp, _ b: ListedApp) -> Bool {
            if a.isPlaying != b.isPlaying { return a.isPlaying }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    /// Playing apps come first.
    private(set) var listedApps: [ListedApp] = []
    /// Called with all known apps, also silent ones, after every change.
    @ObservationIgnored var onChange: ([AudioApp]) -> Void = { _ in }

    /// Where the system's own name is too short to be clear.
    private static let displayNames = ["com.apple.Music": "Apple Music"]

    private struct Tracked {
        var process: AudioProcess
        let listeners: [PropertyListener]
    }

    @ObservationIgnored private var tracked: [AudioObjectID: Tracked] = [:]
    @ObservationIgnored private var listListener: PropertyListener?
    /// Names and icons do not change while an app runs, and reading them is slow.
    @ObservationIgnored private var knownApps: [String: ListedApp] = [:]
    @ObservationIgnored private var heardPaths: Set<String> = []
    @ObservationIgnored private var quitWatch: Task<Void, Never>?

    func start() {
        do {
            listListener = try PropertyListener(.system, kAudioHardwarePropertyProcessObjectList) { [weak self] in
                self?.reloadProcesses()
            }
        } catch {
            Logger.audio.error("App list will not update: \(error.localizedDescription, privacy: .public)")
        }
        reloadProcesses()
        // A paused app stays in the list until it quits, and Core Audio does not tell us about that.
        quitWatch = Task { [weak self] in
            let center = NSWorkspace.shared.notificationCenter
            for await _ in center.notifications(named: NSWorkspace.didTerminateApplicationNotification).map({ _ in () }) {
                self?.publish()
            }
        }
    }

    private func reloadProcesses() {
        let ids: [AudioObjectID]
        do {
            ids = try AudioObjectID.system.readObjectIDs(kAudioHardwarePropertyProcessObjectList)
        } catch {
            Logger.audio.error("Process list failed: \(error.localizedDescription, privacy: .public)")
            return
        }
        let current = Set(ids)
        tracked = tracked.filter { current.contains($0.key) }
        for id in ids where tracked[id] == nil {
            track(id)
        }
        publish()
    }

    private func track(_ id: AudioObjectID) {
        // A process may quit between the list and these reads. Then it is simply skipped.
        guard let pid = try? id.read(kAudioProcessPropertyPID, initial: pid_t(-1)),
              pid != ProcessInfo.processInfo.processIdentifier else { return }
        let process = AudioProcess(
            objectID: id,
            bundleID: (try? id.readString(kAudioProcessPropertyBundleID)) ?? "",
            executablePath: Self.executablePath(of: pid),
            isPlaying: Self.isPlaying(id))
        tracked[id] = Tracked(process: process, listeners: listenToPlaying(id, name: process.bundleID))
        logIfUnknown(process)
    }

    /// macOS accepts a listener for `IsRunningOutput` itself, but never calls it (checked on 26.6).
    /// These two do change when sound starts or stops. The second one also covers an app that
    /// stops playing while its microphone stays on.
    private func listenToPlaying(_ id: AudioObjectID, name: String) -> [PropertyListener] {
        do {
            return [
                try PropertyListener(id, kAudioProcessPropertyIsRunning) { [weak self] in
                    self?.updatePlaying(id)
                },
                try PropertyListener(id, kAudioProcessPropertyDevices, scope: kAudioObjectPropertyScopeOutput) { [weak self] in
                    self?.updatePlaying(id)
                },
            ]
        } catch {
            Logger.audio.error("No updates for \(name, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    private func updatePlaying(_ id: AudioObjectID) {
        guard var entry = tracked[id] else { return }
        entry.process.isPlaying = Self.isPlaying(id)
        tracked[id] = entry
        logIfUnknown(entry.process)
        publish()
    }

    private func publish() {
        let apps = AudioAppGrouping.apps(from: tracked.values.map(\.process), safariPath: safariPath)
        let playing = Set(apps.filter(\.isPlaying).map(\.path))
        heardPaths = heardPaths.filter { runningApp(at: $0) != nil }.union(playing)

        let before = listedApps.filter(\.isPlaying).map(\.id)
        listedApps = heardPaths
            .map { path in
                var app = describe(path: path)
                app.isPlaying = playing.contains(path)
                return app
            }
            .sorted(by: ListedApp.isBefore)
        let now = listedApps.filter(\.isPlaying)
        if now.map(\.id) != before {
            Logger.audio.notice("Playing: \(now.map(\.name).joined(separator: ", "), privacy: .public)")
        }
        onChange(apps)
    }

    private func runningApp(at path: String) -> NSRunningApplication? {
        // The same folder can be called /tmp or /private/tmp. This brings both to one form.
        let resolved = URL(filePath: path).resolvingSymlinksInPath().path
        return NSWorkspace.shared.runningApplications.first {
            $0.bundleURL?.resolvingSymlinksInPath().path == resolved
        }
    }

    private var safariPath: String? {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Safari").first?.bundleURL?.path
    }

    /// An app that may not be running. `nil` if it is no longer installed.
    func installedApp(_ bundleID: String) -> ListedApp? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map { describe(path: $0.path) }
    }

    private func describe(path: String) -> ListedApp {
        if let known = knownApps[path] { return known }
        let fileName = URL(filePath: path).deletingPathExtension().lastPathComponent
        let bundleID = Self.bundleID(ofAppAt: path)
        let app = ListedApp(
            id: path,
            bundleID: bundleID,
            name: Self.displayNames[bundleID] ?? runningApp(at: path)?.localizedName ?? fileName,
            icon: NSWorkspace.shared.icon(forFile: path))
        knownApps[path] = app
        return app
    }

    static func bundleID(ofAppAt path: String) -> String {
        // Every real app has one. The path is a fallback, so that volumes never get mixed up.
        Bundle(path: path)?.bundleIdentifier ?? path
    }

    /// A playing process that fits no app is missing from the window, so leave a trace of it.
    private func logIfUnknown(_ process: AudioProcess) {
        guard process.isPlaying, AudioAppGrouping.appPath(of: process, safariPath: safariPath) == nil else { return }
        Logger.audio.notice("Playing without an app: \(process.bundleID, privacy: .public) \(process.executablePath, privacy: .public)")
    }

    private static func isPlaying(_ id: AudioObjectID) -> Bool {
        (try? id.read(kAudioProcessPropertyIsRunningOutput, initial: UInt32(0))) == 1
    }

    private static func executablePath(of pid: pid_t) -> String {
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        return String(decoding: buffer.prefix(Int(max(length, 0))), as: UTF8.self)
    }
}
