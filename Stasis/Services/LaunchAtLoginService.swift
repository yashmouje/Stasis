import Defaults
import Foundation
import ServiceManagement
import os.log

@MainActor
@Observable
class LaunchAtLoginService {
    static let shared = LaunchAtLoginService()

    private let logger = Logger(
        subsystem: "com.yashmouje.stasis",
        category: "LaunchAtLoginService"
    )

    private(set) var status: SMAppService.Status = SMAppService.mainApp.status
    private(set) var lastError: String?

    private init() {}

    var isEnabled: Bool {
        status == .enabled
    }

    /// Turned off in System Settings → Login Items, or waiting for the user's approval there.
    var requiresApproval: Bool {
        status == .requiresApproval
    }

    func refresh() {
        status = SMAppService.mainApp.status
    }

    func setEnabled(_ enabled: Bool) {
        Defaults[.launchAtLogin] = enabled
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else if status != .notRegistered && status != .notFound {
                try SMAppService.mainApp.unregister()
            }
            lastError = nil
        } catch {
            logger.error("Failed to \(enabled ? "enable" : "disable") launch at login: \(error)")
            lastError = error.localizedDescription
        }
        refresh()
    }

    /// macOS drops the login item when the app is moved or reinstalled and when it resets
    /// background items (e.g. OS upgrades), while the stored setting still says on. A login item
    /// the user turned off in System Settings reports requiresApproval instead, and is left alone.
    func restoreIfNeeded() {
        refresh()
        guard Defaults[.launchAtLogin], status == .notRegistered || status == .notFound else { return }
        logger.info("Launch at login is on but not registered; registering again")
        setEnabled(true)
    }
}
