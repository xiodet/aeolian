import Observation
import ServiceManagement

/// "Open at login". macOS keeps the setting itself, and the user can also change it in
/// System Settings, so we always ask the system and never store our own copy.
@MainActor
@Observable
final class LoginItem {
    private(set) var isEnabled = false
    /// Switched on here, but the user still has to allow it in System Settings.
    private(set) var needsApproval = false
    private(set) var problem: String?

    func refresh() {
        let status = SMAppService.mainApp.status
        isEnabled = status == .enabled || status == .requiresApproval
        needsApproval = status == .requiresApproval
    }

    func setEnabled(_ enabled: Bool) {
        problem = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            problem = error.localizedDescription
        }
        refresh()
    }

    func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
