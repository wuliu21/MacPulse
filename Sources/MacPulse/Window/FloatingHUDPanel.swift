import AppKit
import SwiftUI
import Combine

@MainActor
public final class FloatingHUDPanel: NSPanel {
    private let settings: HUDSettings
    private let layoutMetrics = HUDLayoutMetrics()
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
        let initialSize: NSSize = (settings.displayMode == .compact)
            ? NSSize(width: 480, height: 48)
            : NSSize(width: 322, height: 440)
        let initialRect = NSRect(origin: .zero, size: initialSize)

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
        self.isMovableByWindowBackground = false
        self.hidesOnDeactivate = false
        self.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .stationary,
            .ignoresCycle
        ]

        let rootView = HUDRootView(
            coordinator: coordinator,
            settings: settings,
            layoutMetrics: layoutMetrics
        )
        let hosting = FirstMouseHostingView(rootView: rootView)
        hosting.frame = initialRect
        self.contentView = hosting
        self.hostingView = hosting

        layoutMetrics.onExpandedSizeChanged = { [weak self] newSize in
            self?.applyMeasuredExpandedSize(newSize)
        }

        applyWindowLayer(settings.windowLayer)
        applyClickThroughState()
        placeInitialWindow(size: initialSize)

        setupBindings()
        setupModifierMonitors()
        setupHoverPollingTimer()
        setupScreenNotifications()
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
                        self.saveWindowAnchor()
                    }
                }
                self.applyClickThroughState()
            }
            .store(in: &cancellables)

        settings.$displayMode
            .removeDuplicates()
            .sink { [weak self] _ in
                guard let self else { return }
                self.unhoverTimestamp = nil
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
        globalFlagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            let optionPressed = event.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.option)
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.settings.isOptionKeyTemporarilyHeld != optionPressed {
                    self.settings.isOptionKeyTemporarilyHeld = optionPressed
                }
            }
        }

        localFlagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            let optionPressed = event.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.option)
            if let self, self.settings.isOptionKeyTemporarilyHeld != optionPressed {
                self.settings.isOptionKeyTemporarilyHeld = optionPressed
            }
            return event
        }
    }

    private func setupHoverPollingTimer() {
        let timer = Timer(timeInterval: 0.025, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.evaluateMouseHover()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.hoverPollTimer = timer
    }

    // Exact geometric hit-testing based on live SwiftUI-measured sizes (zero hardcoded magic numbers)
    private func evaluateMouseHover() {
        guard settings.isDockedToRightEdge, self.isVisible, !isUserDraggingWindow else {
            unhoverTimestamp = nil
            return
        }

        let mouse = NSEvent.mouseLocation
        let panelFrame = self.frame

        if !settings.isEdgeHovered {
            // Collapsed state: strict exact bounds of the visible collapsed badge (extended only to right border)
            let cSize = layoutMetrics.collapsedSize
            let triggerRect = NSRect(
                x: panelFrame.maxX - cSize.width,
                y: panelFrame.maxY - cSize.height,
                width: cSize.width + 12,
                height: cSize.height
            )
            if triggerRect.contains(mouse) {
                unhoverTimestamp = nil
                settings.isEdgeHovered = true
            }
        } else {
            // Expanded state: tight 10pt hysteresis around the ACTUAL visible expanded card/pill
            let eSize = layoutMetrics.expandedSize
            let expandedVisualRect = NSRect(
                x: panelFrame.maxX - eSize.width,
                y: panelFrame.maxY - eSize.height,
                width: eSize.width,
                height: eSize.height
            )
            let keepOpenRect = NSRect(
                x: expandedVisualRect.minX - 10,
                y: expandedVisualRect.minY - 10,
                width: expandedVisualRect.width + 26,
                height: expandedVisualRect.height + 20
            )

            if keepOpenRect.contains(mouse) {
                unhoverTimestamp = nil
            } else {
                let now = CFAbsoluteTimeGetCurrent()
                if let start = unhoverTimestamp {
                    if now - start >= 0.18 {
                        unhoverTimestamp = nil
                        settings.isEdgeHovered = false
                    }
                } else {
                    unhoverTimestamp = now
                }
            }
        }
    }

    fileprivate func isPointInVisibleContent(_ screenPoint: NSPoint) -> Bool {
        let panelFrame = self.frame
        let size = settings.isCollapsedOnRightEdge ? layoutMetrics.collapsedSize : layoutMetrics.expandedSize
        let visibleRect = NSRect(
            x: panelFrame.maxX - size.width,
            y: panelFrame.maxY - size.height,
            width: size.width,
            height: size.height
        )
        return visibleRect.contains(screenPoint)
    }

    private func setupScreenNotifications() {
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

    private func applyMeasuredExpandedSize(_ measured: CGSize) {
        let newSize = NSSize(width: ceil(measured.width), height: ceil(measured.height))
        let oldFrame = self.frame
        if abs(oldFrame.width - newSize.width) < 1 && abs(oldFrame.height - newSize.height) < 1 {
            return
        }

        // Preserve top-right corner strictly when content resizes (e.g. Compact <-> Dashboard or module toggles)
        let topRightX = oldFrame.maxX
        let topRightY = oldFrame.maxY
        var target = NSRect(
            x: topRightX - newSize.width,
            y: topRightY - newSize.height,
            width: newSize.width,
            height: newSize.height
        )

        if settings.isDockedToRightEdge {
            let vf = currentScreenVisibleFrame()
            target.origin.x = vf.maxX - target.width
            target.origin.y = min(max(vf.minY + 12, target.origin.y), vf.maxY - target.height - 12)
        }

        setFrameProgrammatically(target, animate: false)
        if !settings.isDockedToRightEdge {
            clampToVisibleScreenBounds()
        }
        saveWindowAnchor()
    }

    private func placeInitialWindow(size: NSSize) {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "hud.windowMaxX") != nil,
           defaults.object(forKey: "hud.windowMaxY") != nil {
            let maxX = defaults.double(forKey: "hud.windowMaxX")
            let maxY = defaults.double(forKey: "hud.windowMaxY")
            let rect = NSRect(
                x: maxX - size.width,
                y: maxY - size.height,
                width: size.width,
                height: size.height
            )
            setFrameProgrammatically(rect, animate: false)
            if settings.isDockedToRightEdge {
                snapToRightEdge(animate: false)
            } else {
                clampToVisibleScreenBounds()
            }
        } else {
            resetToDefaultTopRightPosition(size: size)
        }
    }

    public func finishManualDrag() {
        let vf = currentScreenVisibleFrame()
        let distToRight = vf.maxX - self.frame.maxX
        if distToRight <= 40 {
            if !settings.isDockedToRightEdge {
                settings.isDockedToRightEdge = true
            }
            snapToRightEdge(animate: true)
            evaluateMouseHover()
        } else {
            if settings.isDockedToRightEdge {
                settings.isDockedToRightEdge = false
            }
            saveWindowAnchor()
        }
    }

    public func snapToRightEdge(animate: Bool) {
        let vf = currentScreenVisibleFrame()
        var target = self.frame
        target.origin.x = vf.maxX - target.width
        target.origin.y = min(max(vf.minY + 12, target.origin.y), vf.maxY - target.height - 12)
        setFrameProgrammatically(target, animate: animate)
        saveWindowAnchor()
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
        saveWindowAnchor()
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
            saveWindowAnchor()
        }
    }

    fileprivate func saveWindowAnchor() {
        let f = self.frame
        UserDefaults.standard.set(f.maxX, forKey: "hud.windowMaxX")
        UserDefaults.standard.set(f.maxY, forKey: "hud.windowMaxY")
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
        let clickPoint = NSEvent.mouseLocation
        guard panel.isPointInVisibleContent(clickPoint) else { return }
        panel.isUserDraggingWindow = true
        dragStartMouseLocation = clickPoint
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
