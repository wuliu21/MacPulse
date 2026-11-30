import AppKit
import SwiftUI
import Combine

@MainActor
public final class FloatingHUDPanel: NSPanel {
    private let settings: HUDSettings
    private var cancellables = Set<AnyCancellable>()
    private var globalFlagsMonitor: Any?
    private var localFlagsMonitor: Any?
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var hoverPollTimer: Timer?
    private var collapseWorkItem: DispatchWorkItem?
    private var hostingView: NSHostingView<HUDRootView>?
    private var isProgrammaticMove = false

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
        self.isMovableByWindowBackground = true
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
        setupMouseHoverMonitors()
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
                guard let self else { return }
                if docked {
                    self.snapToRightEdge(animate: true)
                    self.evaluateMouseHover()
                } else {
                    self.collapseWorkItem?.cancel()
                    self.settings.isEdgeHovered = false
                    // Shift slightly away from the right edge so user sees it undocked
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
            Task { @MainActor [weak self] in
                guard let self else { return }
                let optionPressed = event.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.option)
                if self.settings.isOptionKeyTemporarilyHeld != optionPressed {
                    self.settings.isOptionKeyTemporarilyHeld = optionPressed
                    if !optionPressed {
                        self.evaluateEdgeSnapAfterManualMove()
                        self.saveWindowOrigin()
                    }
                }
            }
        }

        globalFlagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: handleFlags)
        localFlagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
            handleFlags(event)
            return event
        }
    }

    private func setupMouseHoverMonitors() {
        let handleMouseMove: (NSEvent) -> Void = { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.evaluateMouseHover()
            }
        }

        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDragged],
            handler: handleMouseMove
        )
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDragged]
        ) { event in
            handleMouseMove(event)
            return event
        }

        // Lightweight fallback poll so space switches or cursor teleports still trigger hover/collapse reliably
        hoverPollTimer = Timer.scheduledTimer(withTimeInterval: 0.18, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.evaluateMouseHover()
            }
        }
    }

    private func evaluateMouseHover() {
        guard settings.isDockedToRightEdge, self.isVisible else { return }

        // While user is actively dragging with Option key, keep expanded
        if settings.isOptionKeyTemporarilyHeld && NSEvent.pressedMouseButtons != 0 {
            return
        }

        let mouse = NSEvent.mouseLocation
        let panelFrame = self.frame

        if !settings.isEdgeHovered {
            // Currently collapsed on the right edge: trigger zone is the compact right-edge tab
            let triggerWidth: CGFloat = 68
            let triggerHeight: CGFloat = 178
            let triggerRect = NSRect(
                x: panelFrame.maxX - triggerWidth,
                y: panelFrame.maxY - triggerHeight,
                width: triggerWidth + 12,
                height: triggerHeight + 8
            )
            if triggerRect.contains(mouse) {
                collapseWorkItem?.cancel()
                collapseWorkItem = nil
                settings.isEdgeHovered = true
            }
        } else {
            // Currently expanded: keep expanded while cursor is anywhere over the expanded HUD card (+16pt margin)
            let expandedKeepRect = panelFrame.insetBy(dx: -16, dy: -16)
            if expandedKeepRect.contains(mouse) {
                collapseWorkItem?.cancel()
                collapseWorkItem = nil
            } else if collapseWorkItem == nil {
                let work = DispatchWorkItem { [weak self] in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        self.collapseWorkItem = nil
                        let currentMouse = NSEvent.mouseLocation
                        if !self.frame.insetBy(dx: -16, dy: -16).contains(currentMouse) {
                            self.settings.isEdgeHovered = false
                        }
                    }
                }
                collapseWorkItem = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.16, execute: work)
            }
        }
    }

    private func setupScreenAndMoveNotifications() {
        NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification,
            object: self,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isProgrammaticMove else { return }
                self.saveWindowOrigin()
            }
        }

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

    public func evaluateEdgeSnapAfterManualMove() {
        let vf = currentScreenVisibleFrame()
        let distToRight = vf.maxX - self.frame.maxX
        if distToRight <= 36 {
            if !settings.isDockedToRightEdge {
                settings.isDockedToRightEdge = true
            }
            snapToRightEdge(animate: true)
        } else {
            if settings.isDockedToRightEdge {
                settings.isDockedToRightEdge = false
            }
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
        // Measure expanded size so the container accommodates the full expanded HUD smoothly
        let newSize: NSSize
        switch settings.displayMode {
        case .dashboard:
            let fitting = hosting.fittingSize
            newSize = NSSize(width: max(322, fitting.width), height: max(260, fitting.height))
        case .compact:
            let fitting = hosting.fittingSize
            newSize = NSSize(width: max(460, fitting.width), height: max(150, fitting.height))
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

    private func saveWindowOrigin() {
        let origin = self.frame.origin
        UserDefaults.standard.set(origin.x, forKey: "hud.windowOriginX")
        UserDefaults.standard.set(origin.y, forKey: "hud.windowOriginY")
    }
}

private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        return true
    }

    override var mouseDownCanMoveWindow: Bool {
        return true
    }

    override func mouseDown(with event: NSEvent) {
        self.window?.performDrag(with: event)
        if let panel = self.window as? FloatingHUDPanel {
            panel.evaluateEdgeSnapAfterManualMove()
        }
    }
}
