import AppKit
import SwiftUI

struct VisibilityConditions: Equatable {
    var systemAsleep = false
    var displaysAsleep = false
    var sessionInactive = false

    func isVisible(occluded: Bool) -> Bool {
        !(occluded || systemAsleep || displaysAsleep || sessionInactive)
    }
}

final class DesktopWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    // Keeps the window over the whole screen, menu bar area included.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// One borderless window per enabled screen, between the desktop picture and the desktop icons.
@MainActor
public final class DesktopWindowController: NSObject {
    public static var windowLevel: NSWindow.Level {
        NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
    }

    /// Reports when rendering for a screen should run or pause.
    public var onVisibilityChange: ((_ screenID: String, _ isVisible: Bool) -> Void)?

    public var enabledDisplayIDs: [String]? {
        didSet { if enabledDisplayIDs != oldValue { reconcile() } }
    }

    public var isTransparent = false {
        didSet { windows.values.forEach(applyTransparency) }
    }

    private let content: (String) -> AnyView
    private var windows: [String: DesktopWindow] = [:]
    private var reported: [String: Bool] = [:]
    private var conditions = VisibilityConditions()
    private var isRunning = false
    private var covered: Set<String> = []
    private var coverageTimer: Timer?

    public init(content: @escaping (_ screenID: String) -> AnyView) {
        self.content = content
        super.init()
    }

    public var screenIDs: [String] { windows.keys.sorted() }

    public func window(for screenID: String) -> NSWindow? { windows[screenID] }

    public func isVisible(_ screenID: String) -> Bool { reported[screenID] ?? false }

    public func start() {
        guard !isRunning else { return }
        isRunning = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(occlusionChanged(_:)),
            name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        let workspace = NSWorkspace.shared.notificationCenter
        let names: [NSNotification.Name] = [
            NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
            NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
            NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification,
        ]
        for name in names {
            workspace.addObserver(self, selector: #selector(workspaceChanged), name: name, object: nil)
        }
        // No notification tells when other applications' windows move.
        let timer = Timer(timeInterval: 1, target: self, selector: #selector(checkCoverage), userInfo: nil, repeats: true)
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        coverageTimer = timer
        reconcile()
    }

    public func stop() {
        guard isRunning else { return }
        isRunning = false
        coverageTimer?.invalidate()
        coverageTimer = nil
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        for id in Array(windows.keys) { remove(id) }
    }

    private func reconcile() {
        guard isRunning else { return }
        let screens = ScreenSelection.selected(from: DisplayInfo.connected(), enabled: enabledDisplayIDs)
        let wanted = Set(screens.map(\.id))
        for id in Array(windows.keys) where !wanted.contains(id) { remove(id) }
        for screen in screens {
            if let window = windows[screen.id] {
                window.setFrame(screen.frame, display: true)
            } else {
                add(screen)
            }
        }
    }

    private func add(_ screen: DisplayInfo) {
        let window = DesktopWindow(
            contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.level = Self.windowLevel
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.isExcludedFromWindowsMenu = true
        window.canHide = false
        window.hasShadow = false
        window.animationBehavior = .none
        applyTransparency(window)

        let host = NSHostingView(rootView: content(screen.id))
        host.sizingOptions = []
        host.safeAreaRegions = []
        window.contentView = host
        window.setFrame(screen.frame, display: true)
        windows[screen.id] = window
        window.orderFrontRegardless()

        report(screen.id, !conditionsBlock)
        // The occlusion state is only meaningful once the window server has placed the window.
        perform(#selector(updateVisibility), with: nil, afterDelay: 1)
    }

    private func remove(_ id: String) {
        guard let window = windows.removeValue(forKey: id) else { return }
        window.orderOut(nil)
        window.contentView = nil
        window.close()
        report(id, false)
        reported[id] = nil
        covered.remove(id)
    }

    private func applyTransparency(_ window: DesktopWindow) {
        window.isOpaque = !isTransparent
        window.backgroundColor = isTransparent ? .clear : .black
    }

    private var conditionsBlock: Bool { !conditions.isVisible(occluded: false) }

    private func report(_ id: String, _ visible: Bool) {
        guard reported[id] != visible else { return }
        reported[id] = visible
        onVisibilityChange?(id, visible)
    }

    @objc private func updateVisibility() {
        for (id, window) in windows { update(id, window) }
    }

    private func update(_ id: String, _ window: NSWindow) {
        let occluded = covered.contains(id) || !window.occlusionState.contains(.visible)
        report(id, conditions.isVisible(occluded: occluded))
    }

    @objc private func checkCoverage() {
        guard !conditionsBlock, let primary = NSScreen.screens.first?.frame else { return }
        let others = Coverage.applicationWindows()
        var found: Set<String> = []
        for screen in NSScreen.screens {
            // What is left once the menu bar and the Dock are set aside, in Core Graphics coordinates.
            var area = screen.visibleFrame
            area.origin.y = primary.maxY - area.maxY
            let id = DisplayInfo.stableID(of: screen)
            if windows[id] != nil, Coverage.isCovered(area, by: others) { found.insert(id) }
        }
        guard found != covered else { return }
        covered = found
        updateVisibility()
    }

    @objc private func screensChanged() { reconcile() }

    // Only the window concerned: a window just added may not have its state yet.
    @objc private func occlusionChanged(_ notification: Notification) {
        for (id, window) in windows where window === notification.object as? NSWindow { update(id, window) }
    }

    @objc private func workspaceChanged(_ notification: Notification) {
        switch notification.name {
        case NSWorkspace.willSleepNotification: conditions.systemAsleep = true
        case NSWorkspace.didWakeNotification: conditions.systemAsleep = false
        case NSWorkspace.screensDidSleepNotification: conditions.displaysAsleep = true
        case NSWorkspace.screensDidWakeNotification: conditions.displaysAsleep = false
        case NSWorkspace.sessionDidResignActiveNotification: conditions.sessionInactive = true
        case NSWorkspace.sessionDidBecomeActiveNotification: conditions.sessionInactive = false
        default: return
        }
        updateVisibility()
    }
}
