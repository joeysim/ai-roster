import Foundation
import ServiceManagement

/// Launch at login via SMAppService (macOS 13+).
enum LaunchAtLogin {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    /// Registers/unregisters the main app. Throws with a readable message when
    /// macOS refuses (e.g. the app is not in /Applications or unsigned).
    static func setEnabled(_ enabled: Bool) throws {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            throw LaunchAtLoginError(message: error.localizedDescription)
        }
    }
}

struct LaunchAtLoginError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
