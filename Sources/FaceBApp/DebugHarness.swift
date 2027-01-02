#if DEBUG
import AppKit
import FaceBCore
import ImageIO
import NowPlaying
import RoomKit

/// Development only, absent from release builds.
///
/// `FACEB_FAKE_PLAYER=1` replaces the system player by one that only prints the commands it receives.
/// `FACEB_SCRIPT="wait 5; click next; framing close; quit"` drives the app without mouse or keyboard.
@MainActor
final class FakePlayer: NowPlayingProviding {
    private(set) var state = PlaybackState(
        track: Track(
            id: "1", title: "Morceau d'essai", artist: "Artiste", album: "Album", duration: 200,
            sourceBundleID: "com.apple.Music"),
        isPlaying: true, elapsed: 60)
    let history: [Track] = []
    var onChange: (() -> Void)?

    func start() {}
    func stop() {}

    func send(_ command: PlayerCommand) {
        print("fake player received \(command)")
        if command == .togglePlayPause {
            state = PlaybackState(track: state.track, isPlaying: !state.isPlaying, elapsed: state.position(at: Date()))
            onChange?()
        }
    }
}

@MainActor
func makePlayer() -> any NowPlayingProviding {
    ProcessInfo.processInfo.environment["FACEB_FAKE_PLAYER"] == "1"
        ? FakePlayer() : SystemNowPlaying(allowAllApps: false)
}

/// With the fake player, invented words, three seconds each, and nothing asked to the network.
@MainActor
func makeLyrics() -> LyricsFinder {
    guard ProcessInfo.processInfo.environment["FACEB_FAKE_PLAYER"] == "1" else { return LyricsFinder() }
    let words = [
        "Une ligne d’essai se pose sur le mur", "La suivante attend son tour", "",
        "Celle-ci est plus longue, pour voir comment elle passe sur deux lignes", "Puis une courte",
    ]
    let lines = (0..<66).map { (i: Int) -> String in
        let time = String(format: "[%02d:%02d.00]", i * 3 / 60, i * 3 % 60)
        return time + words[i % words.count]
    }
    let answer = try? JSONSerialization.data(withJSONObject: ["syncedLyrics": lines.joined(separator: "\n")])
    return LyricsFinder(fetch: { url in
        print("would ask \(url)")
        return answer
    })
}

@MainActor
enum DebugHarness {
    static func run(_ app: AppController) {
        setvbuf(stdout, nil, _IOLBF, 0)
        if app.player is FakePlayer { app.openApplication = { print("would open \($0.lastPathComponent)") } }
        guard let script = ProcessInfo.processInfo.environment["FACEB_SCRIPT"] else { return }
        Task {
            for step in script.split(separator: ";") {
                let words = step.split(separator: " ").map(String.init)
                guard let verb = words.first else { continue }
                print("> \(step.trimmingCharacters(in: .whitespaces))")
                await perform(verb, words.dropFirst().joined(separator: " "), app)
            }
        }
    }

    private static func perform(_ verb: String, _ argument: String, _ app: AppController) async {
        var settings = app.settings
        switch verb {
        case "wait": try? await Task.sleep(for: .seconds(Double(argument) ?? 1))
        case "click":
            let labels = [
                "previous": "Morceau précédent", "next": "Morceau suivant", "turntable": "Lecture ou pause",
                "lamp": "Allumer ou éteindre la lampe", "current": "Ouvrir le lecteur de musique",
                "stack": "Ouvrir le lecteur de musique (autres pochettes)",
            ]
            let panels = app.zones.panelWindows.filter { $0.contentView?.accessibilityLabel() == labels[argument] }
            print("panels: \(panels.count)")
            _ = panels.first?.contentView?.accessibilityPerformPress()
        case "decor": Decor(rawValue: argument).map { settings.use($0) }
        case "save": app.keepDecor(settings.decor, as: argument)
        case "restore":
            app.savedDecors.named(argument).map(app.restore)
            settings = app.settings
        case "ask-save": app.shellSaveDecor()
        case "ask-restore": app.savedDecors.named(argument).map { app.shellRestoreDecor($0.id) }
        case "framing": CameraFraming(rawValue: argument).map { settings.framing = $0 }
        case "ambience": AmbienceMode(rawValue: argument).map { settings.ambience = $0 }
        case "tint": settings.lampFollowsCover = argument == "true"
        case "realistic": settings.isRealistic = argument == "true"
        case "transparent": settings.transparentBackground = argument == "true"
        case "lyrics": settings.showsLyrics = argument == "true"
        case "place":
            let values = argument.split(separator: ",").compactMap { Double($0) }
            if values.count == 2 { settings.lyricsPlace = LyricsPlace(x: values[0], y: values[1]) }
        case "cover": app.desktop.screenIDs.forEach { app.desktop.onVisibilityChange?($0, false) }
        case "zones": settings.clickZonesEnabled = argument == "true"
        case "screens": settings.enabledDisplayIDs = argument == "all" ? nil : Array(app.desktop.screenIDs.prefix(1))
        case "timezone":
            NSTimeZone.default = TimeZone(identifier: argument) ?? .current
            NotificationCenter.default.post(name: .NSSystemTimeZoneDidChange, object: nil)
        case "editor": app.shellArrangeRoom()
        case "settings": app.shellOpenSettings()
        case "key":
            let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                windowNumber: NSApp.keyWindow?.windowNumber ?? 0, context: nil, characters: argument,
                charactersIgnoringModifiers: argument, isARepeat: false, keyCode: 0)
            print("handled: \(event.map { NSApp.mainMenu?.performKeyEquivalent(with: $0) ?? false } ?? false)")
        case "nudge": nudge(app)
        case "close": NSApp.windows.filter { $0.isVisible && $0.styleMask.contains(.closable) }.forEach { $0.performClose(nil) }
        case "uncover": app.desktop.screenIDs.forEach { app.desktop.onVisibilityChange?($0, true) }
        case "report": report(app)
        case "quit": app.shellQuit()
        default: print("unknown step")
        }
        if settings != app.settings { app.shellUpdate(settings) }
    }

    /// Selects the turntable in the editor and pushes it with the arrow keys, through the events of its view.
    private static func nudge(_ app: AppController) {
        func find(_ view: NSView) -> NSView? {
            String(describing: type(of: view)) == "CanvasNSView" ? view : view.subviews.lazy.compactMap(find).first
        }
        guard let window = app.editor.window, let canvas = window.contentView.flatMap(find),
            let rect = app.editor.scene?.hotspotRect(.turntable, viewSize: canvas.bounds.size)
        else { return print("no editor canvas") }
        let point = canvas.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            else { continue }
            if type == .leftMouseDown { canvas.mouseDown(with: event) } else { canvas.mouseUp(with: event) }
        }
        let arrow = String(UnicodeScalar(UInt16(NSLeftArrowFunctionKey))!)
        for _ in 0..<5 {
            guard let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                context: nil, characters: arrow, charactersIgnoringModifiers: arrow, isARepeat: false, keyCode: 123)
            else { continue }
            canvas.keyDown(with: event)
        }
    }

    private static func report(_ app: AppController) {
        let state = app.player.state
        let size = state.track?.artwork
            .flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }
            .flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] }
            .map { "\($0[kCGImagePropertyPixelWidth] ?? 0)x\($0[kCGImagePropertyPixelHeight] ?? 0)" }
        print("track: \(state.track?.title ?? "none") | playing \(state.isPlaying) | \(Int(state.position(at: Date())))"
            + "/\(Int(state.track?.duration ?? 0)) s | artwork \(size ?? "none") | history \(app.player.history.map(\.title))")
        print("decor: \(app.settings.decor) | saved \(app.savedDecors.map(\.name)) | shown "
            + "\(app.savedDecors.first { $0.id == app.menu.shownDecor }?.name ?? "none")")
        for (id, scene) in app.rooms {
            print("\(type(of: scene)) screen \(id.prefix(8)): window \(app.desktop.window(for: id)?.windowNumber ?? 0) "
                + "\(app.desktop.window(for: id)?.frame ?? .zero) visible \(app.desktop.isVisible(id)) "
                + "paused \(scene.isPaused) lamp \(scene.isLampOn) ambience \(scene.ambience) framing \(scene.framing)")
        }
        for (id, room) in app.rooms {
            guard let scene = room as? RoomScene else { continue }
            let turntable = scene.layout.objects.first { $0.assetID == "faceb.turntable" }
            print("turntable on \(id.prefix(8)): x \(turntable?.position.x ?? 0)")
        }
        for (id, host) in app.hosts {
            let line = host.lyrics.flatMap { shown in shown.index(at: Date()).map { shown.lyrics.lines[$0] } }
            print("lyrics on \(id.prefix(8)): \(line.map { "\($0.time) s, \($0.text)" } ?? "none")")
        }
        for panel in app.zones.panelWindows {
            print("zone \(panel.contentView?.accessibilityLabel() ?? "") \(panel.frame)")
        }
        for window in NSApp.windows where window.isVisible && !window.title.isEmpty {
            print("window '\(window.title)' \(window.windowNumber) \(window.frame.size) key \(window.isKeyWindow)")
        }
        print("menu: \(app.menu.playback.track?.title ?? "-") | status \(app.menu.statusLine ?? "-")")
        let next = AmbienceClock.nextBoundary(after: Date(), calendar: .current)
        print("policy \(NSApp.activationPolicy().rawValue) | next ambience check \(next?.description(with: .current) ?? "-")")
    }
}
#else
import FaceBCore
import NowPlaying

@MainActor
func makePlayer() -> any NowPlayingProviding { SystemNowPlaying(allowAllApps: false) }

@MainActor
func makeLyrics() -> LyricsFinder { LyricsFinder() }
#endif
