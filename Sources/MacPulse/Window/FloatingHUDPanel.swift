import AppKit
import SwiftUI
import Combine

@MainActor
public final class FloatingHUDPanel: NSPanel {
    private let settings: HUDSettings
    private var cancellables = Set<AnyCancellable>()
    private var globalFlagsMonitor: Any?
    private var localFlagsMonitor: Any?
    private var hoverPollTimer: Timer?
    private var unhoverTimestamp: CFAbsoluteTime?
    private var hostingView: NSHostingView<HUDRootView>?
    private var isProgrammaticMove = false
    fileprivate var isUserDraggingWindow = false

    public init(coordinator: TelemetryCoordinator, settings: HUDSettings) {
        self.settings = settings
        let initialRect = NSRect(x: 0, y: 0, width: 322, height: 460)

        super.init(
            contentRect: initialRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        self.isFloatingPanel = true
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = true
        self.isMovableByWindowBackground = false // Handled smoothly by FirstMouseHostingView 1:1 drag tracker
        self.hidesOnDeactivate = false
        self.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .stationary,
            .ignoresCycle
        ]

        let rootView = HUDRootView(coordinator: coordinator, settings: settings)
        let hosting = FirstMouseHostingView(rootView: rootView)
        hosting.frame = initialRect
        self.contentView = hosting
        self.hostingView = hosting

        applyWindowLayer(settings.windowLayer)
        applyClickThroughState()
        updateContentSizePreservingTopRight(initialPlacement: true)

        setupBindings()
        setupModifierMonitors()
        setupHoverPollingTimer()
        setupScreenAndMoveNotifications()
    }

    override public var canBecomeKey: Bool {
        return !settings.effectiveClickThrough
    }

    override public var canBecomeMain: Bool {
        return false
    }

    private func setupBindings() {
        settings.$windowLayer
            .sink { [weak self] layer in
                self?.applyWindowLayer(layer)
            }
            .store(in: &cancellables)

        Publishers.CombineLatest3(
            settings.$isClickThroughLocked,
            settings.$isOptionKeyTemporarilyHeld,
            settings.$isEdgeHovered
        )
        .sink { [weak self] _, _, _ in
            self?.applyClickThroughState()
        }
        .store(in: &cancellables)

        settings.$isDockedToRightEdge
            .removeDuplicates()
            .sink { [weak self] docked in
                guard let self, !self.isUserDraggingWindow else { return }
                if docked {
                    self.snapToRightEdge(animate: true)
                    self.evaluateMouseHover()
                } else {
                    self.unhoverTimestamp = nil
                    self.settings.isEdgeHovered = false
                    let screenFrame = self.currentScreenVisibleFrame()
                    if abs(screenFrame.maxX - self.frame.maxX) < 12 {
                        var f = self.frame
                        f.origin.x = screenFrame.maxX - f.width - 20
                        self.setFrameProgrammatically(f, animate: true)
                        self.saveWindowOrigin()
                    }
                }
                self.applyClickThroughState()
            }
            .store(in: &cancellables)

        Publishers.CombineLatest4(
            settings.$displayMode,
            settings.$showPerCoreBars,
            settings.$showThermalAndPower,
            Publishers.CombineLatest3(settings.$showNetworkAndDisk, settings.$showTopProcesses, settings.$language)
        )
        .sink { [weak self] _, _, _, _ in
            DispatchQueue.main.async {
                self?.updateContentSizePreservingTopRight(initialPlacement: false)
            }
        }
        .store(in: &cancellables)
    }

    private func applyWindowLayer(_ layer: HUDWindowLayer) {
        switch layer {
        case .floatingTop:
            self.level = .statusBar
        case .desktopWallpaper:
            let desktopLevel = Int(CGWindowLevelForKey(.desktopWindow)) + 1
            self.level = NSWindow.Level(rawValue: desktopLevel)
        }
    }

    private func applyClickThroughState() {
        let shouldIgnore = settings.effectiveClickThrough
        if self.ignoresMouseEvents != shouldIgnore {
            self.ignoresMouseEvents = shouldIgnore
        }
    }

    private func setupModifierMonitors() {
        let handleFlags: (NSEvent) -> Void = { [weak self] event in
            guard let self else { return }
            let optionPressed = event.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.option)
            if self.settings.isOptionKeyTemporarilyHeld != optionPressed {
                self.settings.isOptionKeyTemporarilyHeld = optionPressed
            }
        }

        globalFlagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            Task { @MainActor [weak self] in
                handleFlags(event)
            }
        }
        localFlagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
            handleFlags(event)
            return event
        }
    }

    // Zero-allocation 40Hz main RunLoop hover tracker (eliminates Task-flood lag from 1000Hz mouseMoved events)
    private func setupHoverPollingTimer() {
        let timer = Timer(timeInterval: 0.025, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.evaluateMouseHover()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.hoverPollTimer = timer
    }

    private func evaluateMouseHover() {
        guard settings.isDockedToRightEdge, self.isVisible, !isUserDraggingWindow else {
            unhoverTimestamp = nil
            return
        }

        let mouse = NSEvent.mouseLocation
        let panelFrame = self.frame

        if !settings.isEdgeHovered {
            // Collapsed state: generous right-edge trigger zone covering the mini tab all the way to screen border
            let triggerWidth: CGFloat = 78
            let triggerHeight: CGFloat = 215
            let triggerRect = NSRect(
                x: panelFrame.maxX - triggerWidth,
                y: panelFrame.maxY - triggerHeight,
                width: triggerWidth + 24,
                height: triggerHeight + 16
            )
            if triggerRect.contains(mouse) {
                unhoverTimestamp = nil
                settings.isEdgeHovered = true
            }
        } else {
            // Expanded state: generous 26pt hysteresis margin around the entire expanded HUD
            let expandedKeepRect = panelFrame.insetBy(dx: -26, dy: -26)
            if expandedKeepRect.contains(mouse) {
                unhoverTimestamp = nil
            } else {
                let now = CFAbsoluteTimeGetCurrent()
                if let start = unhoverTimestamp {
                    if now - start >= 0.22 {
                        unhoverTimestamp = nil
                        settings.isEdgeHovered = false
                    }
                } else {
                    unhoverTimestamp = now
                }
            }
        }
    }

    private func setupScreenAndMoveNotifications() {
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.settings.isDockedToRightEdge {
                    self.snapToRightEdge(animate: false)
                } else {
                    self.clampToVisibleScreenBounds()
                }
            }
        }
    }

    public func finishManualDrag() {
        let vf = currentScreenVisibleFrame()
        let distToRight = vf.maxX - self.frame.maxX
        if distToRight <= 44 {
            if !settings.isDockedToRightEdge {
                settings.isDockedToRightEdge = true
            }
            // Keep hovered immediately after dropping on the right edge if cursor is still inside
            settings.isEdgeHovered = self.frame.insetBy(dx: -20, dy: -20).contains(NSEvent.mouseLocation)
            snapToRightEdge(animate: true)
        } else {
            if settings.isDockedToRightEdge {
                settings.isDockedToRightEdge = false
            }
            saveWindowOrigin()
        }
    }

    public func snapToRightEdge(animate: Bool) {
        let vf = currentScreenVisibleFrame()
        var target = self.frame
        target.origin.x = vf.maxX - target.width
        target.origin.y = min(max(vf.minY + 12, target.origin.y), vf.maxY - target.height - 12)
        setFrameProgrammatically(target, animate: animate)
        saveWindowOrigin()
    }

    private func currentScreenVisibleFrame() -> NSRect {
        let center = NSPoint(x: self.frame.midX, y: self.frame.midY)
        if let match = NSScreen.screens.first(where: { $0.frame.contains(center) }) {
            return match.visibleFrame
        }
        return (self.screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    }

    private func setFrameProgrammatically(_ rect: NSRect, animate: Bool) {
        isProgrammaticMove = true
        self.setFrame(rect, display: true, animate: animate)
        isProgrammaticMove = false
    }

    public func updateContentSizePreservingTopRight(initialPlacement: Bool) {
        guard let hosting = hostingView else { return }
        hosting.layoutSubtreeIfNeeded()
        let fitting = hosting.fittingSize
        let newSize: NSSize
        switch settings.displayMode {
        case .dashboard:
            newSize = NSSize(width: max(324, fitting.width), height: max(260, fitting.height))
        case .compact:
            newSize = NSSize(width: max(465, fitting.width), height: max(180, fitting.height))
        }

        if initialPlacement {
            let defaults = UserDefaults.standard
            if defaults.object(forKey: "hud.windowOriginX") != nil,
               defaults.object(forKey: "hud.windowOriginY") != nil {
                let savedX = defaults.double(forKey: "hud.windowOriginX")
                let savedY = defaults.double(forKey: "hud.windowOriginY")
                setFrameProgrammatically(NSRect(origin: NSPoint(x: savedX, y: savedY), size: newSize), animate: false)
                if settings.isDockedToRightEdge {
                    snapToRightEdge(animate: false)
                } else {
                    clampToVisibleScreenBounds()
                }
            } else {
                resetToDefaultTopRightPosition(size: newSize)
            }
        } else {
            let oldFrame = self.frame
            let topRightX = oldFrame.maxX
            let topRightY = oldFrame.maxY
            let newOrigin = NSPoint(x: topRightX - newSize.width, y: topRightY - newSize.height)
            setFrameProgrammatically(NSRect(origin: newOrigin, size: newSize), animate: false)
            if settings.isDockedToRightEdge {
                snapToRightEdge(animate: false)
            } else {
                clampToVisibleScreenBounds()
            }
        }
    }

    public func resetToDefaultTopRightPosition(size: NSSize? = nil) {
        let targetSize = size ?? self.frame.size
        let screenFrame = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let rightPadding: CGFloat = settings.isDockedToRightEdge ? 0 : 20
        let origin = NSPoint(
            x: screenFrame.maxX - targetSize.width - rightPadding,
            y: screenFrame.maxY - targetSize.height - 16
        )
        setFrameProgrammatically(NSRect(origin: origin, size: targetSize), animate: true)
        saveWindowOrigin()
    }

    public func clampToVisibleScreenBounds() {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return }

        let currentFrame = self.frame
        let isVisibleOnAnyScreen = screens.contains { screen in
            screen.visibleFrame.intersects(currentFrame.insetBy(dx: 24, dy: 24))
        }

        if !isVisibleOnAnyScreen, let primary = NSScreen.main ?? screens.first {
            let vf = primary.visibleFrame
            let clampedX = min(max(vf.minX + 12, currentFrame.origin.x), vf.maxX - currentFrame.width - 12)
            let clampedY = min(max(vf.minY + 12, currentFrame.origin.y), vf.maxY - currentFrame.height - 12)
            isProgrammaticMove = true
            self.setFrameOrigin(NSPoint(x: clampedX, y: clampedY))
            isProgrammaticMove = false
            saveWindowOrigin()
        }
    }

    fileprivate func saveWindowOrigin() {
        let origin = self.frame.origin
        UserDefaults.standard.set(origin.x, forKey: "hud.windowOriginX")
        UserDefaults.standard.set(origin.y, forKey: "hud.windowOriginY")
    }
}

private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    private var dragStartMouseLocation: NSPoint = .zero
    private var dragStartWindowOrigin: NSPoint = .zero

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        return true
    }

    override var mouseDownCanMoveWindow: Bool {
        return false
    }

    override func mouseDown(with event: NSEvent) {
        guard let panel = self.window as? FloatingHUDPanel else { return }
        panel.isUserDraggingWindow = true
        dragStartMouseLocation = NSEvent.mouseLocation
        dragStartWindowOrigin = panel.frame.origin
    }

    override func mouseDragged(with event: NSEvent) {
        guard let panel = self.window as? FloatingHUDPanel, panel.isUserDraggingWindow else { return }
        let currentMouse = NSEvent.mouseLocation
        let dx = currentMouse.x - dragStartMouseLocation.x
        let dy = currentMouse.y - dragStartMouseLocation.y
        panel.setFrameOrigin(NSPoint(
            x: dragStartWindowOrigin.x + dx,
            y: dragStartWindowOrigin.y + dy
        ))
    }

    override func mouseUp(with event: NSEvent) {
        guard let panel = self.window as? FloatingHUDPanel, panel.isUserDraggingWindow else { return }
        panel.isUserDraggingWindow = false
        panel.finishManualDrag()
    }
}
