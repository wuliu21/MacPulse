import AppKit
import SwiftUI

private let showHUDNotificationName = Notification.Name("com.macpulse.hud.showHUD")

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    private var settings: HUDSettings!
    private var coordinator: TelemetryCoordinator!
    private var panel: FloatingHUDPanel!
    private var statusBarController: StatusBarController!

    public func applicationDidFinishLaunching(_ notification: Notification) {
        // Single-instance guard: if MacPulse is already running, wake it up and exit cleanly
        if let bundleID = Bundle.main.bundleIdentifier {
            let currentPID = ProcessInfo.processInfo.processIdentifier
            let existing = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .filter { $0.processIdentifier != currentPID && !$0.isTerminated }
            if !existing.isEmpty {
                DistributedNotificationCenter.default().postNotificationName(
                    showHUDNotificationName,
                    object: nil,
                    userInfo: nil,
                    deliverImmediately: true
                )
                NSApp.terminate(nil)
                return
            }
        }

        // Hide Dock icon and Cmd+Tab entry; live purely as a Desktop HUD + Menu Bar utility
        NSApp.setActivationPolicy(.accessory)

        let hudSettings = HUDSettings()
        let telemetry = TelemetryCoordinator(settings: hudSettings)
        let hudPanel = FloatingHUDPanel(coordinator: telemetry, settings: hudSettings)
        let statusBar = StatusBarController(coordinator: telemetry, settings: hudSettings, panel: hudPanel)

        self.settings = hudSettings
        self.coordinator = telemetry
        self.panel = hudPanel
        self.statusBarController = statusBar

        hudPanel.orderFrontRegardless()

        DistributedNotificationCenter.default().addObserver(
            forName: showHUDNotificationName,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.revealHUD()
            }
        }
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        revealHUD()
        return false
    }

    private func revealHUD() {
        guard let panel, let settings else { return }
        panel.orderFrontRegardless()
        if settings.isDockedToRightEdge {
            settings.isEdgeHovered = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { [weak self] in
                guard let self else { return }
                let mouse = NSEvent.mouseLocation
                if !self.panel.frame.insetBy(dx: -16, dy: -16).contains(mouse) {
                    self.settings.isEdgeHovered = false
                }
            }
        }
    }
}

@main
public struct MacPulseMain {
    public static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
