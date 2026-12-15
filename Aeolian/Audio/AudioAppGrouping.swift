import Foundation

/// One process known to Core Audio.
struct AudioProcess: Equatable {
    let objectID: UInt32
    let bundleID: String
    let executablePath: String
    var isPlaying: Bool
}

/// One row in the window: an app together with its helper processes.
struct AudioApp: Equatable, Identifiable {
    /// Path of the `.app`, for example `/Applications/Discord.app`.
    let path: String
    let processes: [AudioProcess]

    var isPlaying: Bool { processes.contains(where: \.isPlaying) }
    var id: String { path }
}

/// Pure logic without Core Audio, so it can be tested on recorded data.
enum AudioAppGrouping {
    /// The app a process belongs to. Helpers live inside their app's folder, so the first `.app`
    /// in the path is the app itself. `nil` for system services, which have no app, and for parts of
    /// macOS such as the charging chime: their sound is not ours to delay or to show.
    static func appPath(of process: AudioProcess, safariPath: String?) -> String? {
        // Safari plays through WebKit's processes, which live outside Safari.app.
        if process.bundleID.hasPrefix("com.apple.WebKit.") { return safariPath }

        let parts = process.executablePath.split(separator: "/")
        guard let index = parts.firstIndex(where: { $0.hasSuffix(".app") }) else { return nil }
        let path = "/" + parts[...index].joined(separator: "/")
        // Apple's real apps, like Music, are in /System/Applications.
        return path.hasPrefix("/System/Library/") ? nil : path
    }

    static func apps(from processes: [AudioProcess], safariPath: String?) -> [AudioApp] {
        var groups: [String: [AudioProcess]] = [:]
        for process in processes {
            guard let path = appPath(of: process, safariPath: safariPath) else { continue }
            groups[path, default: []].append(process)
        }
        return groups
            .map { path, members in
                AudioApp(path: path, processes: members.sorted { $0.objectID < $1.objectID })
            }
            .sorted { $0.path < $1.path }
    }
}
