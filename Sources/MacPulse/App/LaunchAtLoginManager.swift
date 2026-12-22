import Foundation
import AppKit
import ServiceManagement

@MainActor
public final class LaunchAtLoginManager {
    public static let shared = LaunchAtLoginManager()

    private init() {}

    public var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    public var requiresApproval: Bool {
        SMAppService.mainApp.status == .requiresApproval
    }

    public func toggle(language: AppLanguage) {
        do {
            if isEnabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
                if SMAppService.mainApp.status == .requiresApproval {
                    SMAppService.openSystemSettingsLoginItems()
                }
            }
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = language.launchAtLoginFailedTitle
            alert.informativeText = "\(language.launchAtLoginFailedBody)\n\n(\(error.localizedDescription))"
            alert.addButton(withTitle: language.openLoginItemsButton)
            alert.addButton(withTitle: "OK")
            NSApp.activate(ignoringOtherApps: true)
            let response = alert.runModal()
            if response == .alertFirstButtonReturn {
                SMAppService.openSystemSettingsLoginItems()
            }
        }
    }
}
