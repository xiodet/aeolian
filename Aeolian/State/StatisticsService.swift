import AppKit
import CryptoKit
import Darwin
import Foundation
import Observation
import os

/// Anonymous statistics about the load of Aeolian, sent once a day, only if the user turned them on
/// in Settings. See `StatisticsReport` for everything that is sent.
@MainActor
@Observable
final class StatisticsService {
    /// The TelemetryDeck app id of mm's Aeolian. While it is empty, nothing is ever sent.
    static let appID = "62C23996-063C-4F06-81CE-E13270580DF6"
    private static let endpoint = URL(string: "https://nom.telemetrydeck.com/v2/")!

    private static let enabledKey = "sendStatistics"
    private static let lastSentKey = "statisticsSentAt"
    private static let userKey = "statisticsUser"
    private static let askedKey = "statisticsAsked"

    var isEnabled = UserDefaults.standard.bool(forKey: StatisticsService.enabledKey) {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey)
            // A fresh start, so that a report covers only the time with consent.
            cpu = CPUAccumulator()
            controlledAppsMax = 0
        }
    }

    @ObservationIgnored private var cpu = CPUAccumulator()
    @ObservationIgnored private var controlledAppsMax = 0
    @ObservationIgnored private var errorsAtLastReport = 0
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var lastSample: (cpu: Double, at: ContinuousClock.Instant)?

    /// What the mixer knows: whether the window is open, how many apps are controlled, how many failed.
    @ObservationIgnored var state: () -> (isWindowOpen: Bool, controlled: Int, errors: Int) = { (false, 0, 0) }

    /// Asks once, right after the user has given access to the sound: then they are deciding about
    /// privacy anyway. The answer can be changed in Settings.
    func askOnce() {
        guard !UserDefaults.standard.bool(forKey: Self.askedKey) else { return }
        UserDefaults.standard.set(true, forKey: Self.askedKey)
        // After the system's own permission dialog has closed.
        Task {
            try? await Task.sleep(for: .seconds(1))
            let alert = NSAlert()
            alert.messageText = String(localized: "Send anonymous statistics?")
            alert.informativeText = String(localized: "Once a day: the load of Aeolian on the processor and memory, the number of apps it controls, the versions of Aeolian and macOS, the Mac model. No sound, no names of apps or devices. You can change this in Settings.")
            alert.addButton(withTitle: String(localized: "Send"))
            alert.addButton(withTitle: String(localized: "Don't Send"))
            NSApplication.shared.activate()
            isEnabled = alert.runModal() == .alertFirstButtonReturn
        }
    }

    func start() {
        work = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                self?.tick()
            }
        }
    }

    private func tick() {
        let now = ContinuousClock.now
        let cpuNow = Self.processorSeconds()
        defer { lastSample = (cpuNow, now) }
        guard isEnabled, let lastSample else { return }
        let current = state()
        cpu.add(cpuSeconds: cpuNow - lastSample.cpu, wallSeconds: (now - lastSample.at) / .seconds(1), isWindowOpen: current.isWindowOpen)
        controlledAppsMax = max(controlledAppsMax, current.controlled)

        let lastSent = UserDefaults.standard.object(forKey: Self.lastSentKey) as? Date
        guard StatisticsPolicy.shouldSend(isEnabled: isEnabled, appID: Self.appID, lastSent: lastSent, now: .now) else { return }
        send(report())
        UserDefaults.standard.set(Date.now, forKey: Self.lastSentKey)
        errorsAtLastReport = current.errors
        cpu = CPUAccumulator()
        controlledAppsMax = 0
    }

    /// Exactly what would be sent now. Shown in Settings.
    func report() -> StatisticsReport {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return StatisticsReport(
            appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?",
            macOS: "\(version.majorVersion).\(version.minorVersion)",
            macModel: Self.sysctlString("hw.model") ?? "?",
            architecture: Self.architecture,
            language: Bundle.main.preferredLocalizations.first ?? "?",
            cpuWindowClosed: cpu.averageClosed,
            cpuWindowOpen: cpu.averageOpen,
            cpuPeak: cpu.peak,
            memoryMB: Self.memoryMB(),
            controlledAppsMax: controlledAppsMax,
            audioErrors: state().errors - errorsAtLastReport)
    }

    func reportJSON() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? encoder.encode(report())).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    private func send(_ report: StatisticsReport) {
        guard let payload = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(report)) else { return }
        let signal: [String: Any] = [
            "appID": Self.appID,
            "clientUser": Self.anonymousUser(),
            "type": "dailyStats",
            "payload": payload,
            // Development builds land in the test mode of the dashboard, apart from real users.
            "isTestMode": Self.isTestMode,
        ]
        guard let body = try? JSONSerialization.data(withJSONObject: [signal]) else { return }
        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        Task {
            do {
                let (_, response) = try await URLSession.shared.data(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                Logger.audio.notice("Statistics sent: status=\(status)")
            } catch {
                Logger.audio.error("Statistics not sent: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// A random number made on this Mac once, hashed. It only tells two reports of the same Mac apart.
    private static func anonymousUser() -> String {
        let defaults = UserDefaults.standard
        let random = defaults.string(forKey: userKey) ?? {
            let new = UUID().uuidString
            defaults.set(new, forKey: userKey)
            return new
        }()
        return SHA256.hash(data: Data(random.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func processorSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        let seconds = { (time: timeval) in Double(time.tv_sec) + Double(time.tv_usec) / 1_000_000 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }

    private static func memoryMB() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        return Int(info.phys_footprint / 1_048_576)
    }

    private static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }

    private static var isTestMode: Bool {
        #if DEBUG
            true
        #else
            false
        #endif
    }

    private static var architecture: String {
        #if arch(arm64)
            "arm64"
        #else
            "x86_64"
        #endif
    }
}
