import Foundation

/// What anonymous statistics contain, once a day, only if the user turned them on. No sound, no
/// names of apps or devices, nothing about the person. Pure logic, so it can be tested.
struct StatisticsReport: Codable, Equatable {
    var appVersion: String
    var macOS: String
    /// Like "Mac16,13": the kind of Mac, not this one.
    var macModel: String
    var architecture: String
    var language: String
    /// Load of Aeolian in percent of one processor core, on average, with the window closed and open.
    var cpuWindowClosed: Double
    var cpuWindowOpen: Double?
    /// The highest one-minute load.
    var cpuPeak: Double
    var memoryMB: Int
    /// The most apps controlled at once: a number, never their names.
    var controlledAppsMax: Int
    var audioErrors: Int
}

enum StatisticsPolicy {
    static let interval: TimeInterval = 24 * 60 * 60

    /// Without the user's consent or without an address to send to, nothing is ever sent.
    static func shouldSend(isEnabled: Bool, appID: String, lastSent: Date?, now: Date) -> Bool {
        guard isEnabled, !appID.isEmpty else { return false }
        guard let lastSent else { return true }
        return now.timeIntervalSince(lastSent) >= interval
    }
}

/// Adds up processor time between reports.
struct CPUAccumulator: Equatable {
    private var closed = (cpu: 0.0, wall: 0.0)
    private var open = (cpu: 0.0, wall: 0.0)
    private(set) var peak = 0.0

    static func == (a: Self, b: Self) -> Bool {
        a.closed == b.closed && a.open == b.open && a.peak == b.peak
    }

    mutating func add(cpuSeconds: Double, wallSeconds: Double, isWindowOpen: Bool) {
        guard wallSeconds > 0 else { return }
        if isWindowOpen {
            open = (open.cpu + cpuSeconds, open.wall + wallSeconds)
        } else {
            closed = (closed.cpu + cpuSeconds, closed.wall + wallSeconds)
        }
        peak = max(peak, Self.percent(cpuSeconds, wallSeconds))
    }

    var averageClosed: Double { Self.percent(closed.cpu, closed.wall) }
    var averageOpen: Double? { open.wall > 0 ? Self.percent(open.cpu, open.wall) : nil }

    private static func percent(_ cpu: Double, _ wall: Double) -> Double {
        guard wall > 0 else { return 0 }
        // Two decimals are enough, and rounding hides nothing about the person.
        return (cpu / wall * 100 * 100).rounded() / 100
    }
}
