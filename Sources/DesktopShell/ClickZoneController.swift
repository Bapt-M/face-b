import AppKit

/// `rect` is in view coordinates of the screen's desktop window, top left origin.
public typealias ClickZone = (id: String, label: String, rect: CGRect)

final class ClickZonePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

private final class ClickZoneView: NSView {
    var action: () -> Void = {}

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { action() }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self))
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func mouseEntered(with event: NSEvent) { NSCursor.pointingHand.set() }
    override func mouseMoved(with event: NSEvent) { NSCursor.pointingHand.set() }
    override func mouseExited(with event: NSEvent) { NSCursor.arrow.set() }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityPerformPress() -> Bool {
        action()
        return true
    }
}

/// Transparent panels just above the desktop icons, only where something can be clicked.
@MainActor
public final class ClickZoneController: NSObject {
    public static var panelLevel: NSWindow.Level {
        NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
    }

    /// Mirrors `AppSettings.clickZonesEnabled`. When false, no panel exists.
    public var isEnabled = true {
        didSet { if isEnabled != oldValue { refresh() } }
    }

    public var enabledDisplayIDs: [String]? {
        didSet { if enabledDisplayIDs != oldValue { refresh() } }
    }

    private struct Key: Hashable {
        let screenID: String
        let zoneID: String
    }

    private let zones: (String) -> [ClickZone]
    private let onClick: (String, String) -> Void
    private var panels: [Key: ClickZonePanel] = [:]
    private var isRunning = false

    public init(
        zones: @escaping (_ screenID: String) -> [ClickZone],
        onClick: @escaping (_ screenID: String, _ zoneID: String) -> Void
    ) {
        self.zones = zones
        self.onClick = onClick
        super.init()
    }

    public var panelWindows: [NSWindow] { Array(panels.values) }

    public func start() {
        guard !isRunning else { return }
        isRunning = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        refresh()
    }

    public func stop() {
        isRunning = false
        NotificationCenter.default.removeObserver(self)
        refresh()
    }

    /// Call whenever the rectangles move (framing, layout, window size).
    public func refresh() {
        var wanted = Set<Key>()
        if isRunning && isEnabled {
            let screens = ScreenSelection.selected(from: DisplayInfo.connected(), enabled: enabledDisplayIDs)
            for screen in screens {
                for zone in zones(screen.id) {
                    let frame = ScreenCoordinates.globalRect(for: zone.rect, in: screen.frame)
                        .intersection(screen.frame)
                    guard !frame.isNull, frame.width >= 1, frame.height >= 1 else { continue }
                    let key = Key(screenID: screen.id, zoneID: zone.id)
                    wanted.insert(key)
                    place(key, label: zone.label, frame: frame)
                }
            }
        }
        for key in Array(panels.keys) where !wanted.contains(key) {
            panels.removeValue(forKey: key)?.close()
        }
    }

    private func place(_ key: Key, label: String, frame: CGRect) {
        let panel = panels[key] ?? makePanel(for: key, frame: frame)
        panel.setFrame(frame, display: true)
        panel.contentView?.setAccessibilityLabel(label)
        panel.setAccessibilityLabel(label)
        panel.orderFrontRegardless()
    }

    private func makePanel(for key: Key, frame: CGRect) -> ClickZonePanel {
        let panel = ClickZonePanel(
            contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        panel.level = Self.panelLevel
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.canHide = false
        panel.isReleasedWhenClosed = false
        panel.isExcludedFromWindowsMenu = true
        panel.animationBehavior = .none
        panel.acceptsMouseMovedEvents = true
        // Must be set explicitly: otherwise fully transparent pixels let clicks through.
        panel.ignoresMouseEvents = false

        let view = ClickZoneView(frame: CGRect(origin: .zero, size: frame.size))
        view.action = { [weak self] in self?.onClick(key.screenID, key.zoneID) }
        panel.contentView = view
        panels[key] = panel
        return panel
    }

    @objc private func screensChanged() { refresh() }
}
