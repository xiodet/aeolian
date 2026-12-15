import Foundation
import Testing

struct StatisticsTests {
    let now = Date(timeIntervalSince1970: 1_000_000)

    @Test func nothingIsSentWithoutConsent() {
        #expect(!StatisticsPolicy.shouldSend(isEnabled: false, appID: "ID", lastSent: nil, now: now))
    }

    @Test func nothingIsSentWithoutAnAddress() {
        #expect(!StatisticsPolicy.shouldSend(isEnabled: true, appID: "", lastSent: nil, now: now))
    }

    @Test func atMostOnceADay() {
        #expect(StatisticsPolicy.shouldSend(isEnabled: true, appID: "ID", lastSent: nil, now: now))
        #expect(!StatisticsPolicy.shouldSend(isEnabled: true, appID: "ID", lastSent: now.addingTimeInterval(-3600), now: now))
        #expect(StatisticsPolicy.shouldSend(isEnabled: true, appID: "ID", lastSent: now.addingTimeInterval(-86_400), now: now))
    }

    @Test func loadIsAveragedSeparatelyForTheWindow() {
        var cpu = CPUAccumulator()
        cpu.add(cpuSeconds: 0.3, wallSeconds: 60, isWindowOpen: false)
        cpu.add(cpuSeconds: 0.9, wallSeconds: 60, isWindowOpen: false)
        cpu.add(cpuSeconds: 1.8, wallSeconds: 60, isWindowOpen: true)
        #expect(cpu.averageClosed == 1)
        #expect(cpu.averageOpen == 3)
        #expect(cpu.peak == 3)
    }

    @Test func windowNeverOpenedHasNoOpenLoad() {
        var cpu = CPUAccumulator()
        cpu.add(cpuSeconds: 0.3, wallSeconds: 60, isWindowOpen: false)
        #expect(cpu.averageOpen == nil)
    }

    /// Any new field must be added here on purpose, after checking it says nothing about the person.
    @Test func reportHasOnlyTheAgreedFields() throws {
        let report = StatisticsReport(
            appVersion: "1.0.0", macOS: "26.6", macModel: "Mac16,13", architecture: "arm64", language: "ru",
            cpuWindowClosed: 0.3, cpuWindowOpen: 2.6, cpuPeak: 3.1, memoryMB: 42, controlledAppsMax: 3, audioErrors: 0)
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(report)) as? [String: Any]
        #expect(Set(json?.keys ?? [:].keys) == [
            "appVersion", "macOS", "macModel", "architecture", "language", "cpuWindowClosed", "cpuWindowOpen",
            "cpuPeak", "memoryMB", "controlledAppsMax", "audioErrors",
        ])
    }
}
