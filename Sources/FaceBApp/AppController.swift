import AppKit
import DesktopShell
import Editor
import FaceBCore
import NowPlaying
import RoomKit
import SwiftUI
import os

/// Connects the player, the rooms on the desktop, the click zones, the menu and the windows.
@MainActor
final class AppController: NSObject, DesktopShellDelegate {
    private static let log = Logger(subsystem: "FaceB", category: "App")

    let player: any NowPlayingProviding
    private let settingsStore = SettingsStore()
    private let layoutStore = LayoutStore()
    private(set) var settings: AppSettings
    private(set) var hosts: [String: RoomHost] = [:]
    var rooms: [String: any DesktopRoom] { hosts.mapValues(\.room) }
    private let upcoming = UpcomingTracks()
    private let lyrics = makeLyrics()
    private let baker = RealisticBaker()
    private var layout: RoomLayout
    private(set) var desktop: DesktopWindowController!
    private(set) var zones: ClickZoneController!
    let menu = MenuBarController()
    private let model: SettingsModel
    private let settingsWindow: SettingsWindowController
    let editor = EditorWindow()
    private var clock: AmbienceClock!
    /// Set when the user switches the lamp, until the ambience changes.
    private var lampOverride: Bool?
    private var ambience: Ambience
    private var zoneRefreshPending = false
    /// Replaced in development runs, which must not open the real players.
    var openApplication: (URL) -> Void = { url in
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            guard let error else { return }
            AppController.log.error("Cannot open the player: \(error.localizedDescription, privacy: .public)")
        }
    }

    init(player: any NowPlayingProviding) {
        self.player = player
        settings = settingsStore.load()
        layout = layoutStore.load()
        ambience = settings.ambience.resolved(at: Date(), calendar: .current)
        model = SettingsModel(settings: settings)
        settingsWindow = SettingsWindowController(model: model)
        super.init()
        model.delegate = self
        menu.delegate = self
        desktop = DesktopWindowController { [unowned self] id in AnyView(RoomHostView(host: makeHost(for: id))) }
        zones = ClickZoneController(
            zones: { [unowned self] id in clickZones(on: id) },
            onClick: { [unowned self] id, zone in clicked(zone, on: id) })
        clock = AmbienceClock { [unowned self] in refreshAmbience() }
    }

    func start() {
        push()
        desktop.onVisibilityChange = { [weak self] id, isVisible in
            Self.log.notice("Screen \(id, privacy: .public) visible: \(isVisible)")
            self?.hosts[id]?.room.isPaused = !isVisible
            self?.followQueue()
            self?.showLyrics()
        }
        desktop.start()
        zones.start()
        menu.start()
        clock.start()
        baker.onChange = { [weak self] in self?.imagesChanged() }
        upcoming.onChange = { [weak self] in self?.showTracks() }
        lyrics.onChange = { [weak self] in self?.showLyrics() }
        player.onChange = { [weak self] in self?.playerChanged() }
        player.start()
        playerChanged()

        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(
                self, selector: #selector(runningApplicationsChanged), name: name, object: nil)
        }
    }

    func stop() {
        baker.cancel()
        player.onChange = nil
        player.stop()
    }

    // MARK: Rooms

    private func makeHost(for screenID: String) -> RoomHost {
        let host = RoomHost(makeRoom(for: screenID))
        hosts[screenID] = host
        refreshZonesWhenLoaded(host.room)
        return host
    }

    /// The images to show on a screen, or `nil` for live 3D.
    private func pack(on screenID: String) -> RealisticPack? {
        guard settings.isRealistic, !settings.transparentBackground,
            let screen = DisplayInfo.connected().first(where: { $0.id == screenID }),
            RealisticPack.fits(screen.frame.size)
        else { return nil }
        return readyPack
    }

    /// The images of the layout, when they include the framing.
    private var readyPack: RealisticPack? {
        baker.pack(for: layout).flatMap { $0.shows(settings.framing) ? $0 : nil }
    }

    private func makeRoom(for screenID: String) -> any DesktopRoom {
        let room: any DesktopRoom
        if let pack = pack(on: screenID), let realistic = RealisticRoom(pack: pack, layout: layout) {
            room = realistic
        } else {
            let scene = RoomScene(catalog: EditorCatalog.descriptors(), layout: RoomScene.resolved(layout))
            scene.transparentBackground = settings.transparentBackground
            room = scene
        }
        room.framing = settings.framing
        room.ambience = ambience
        matchLamp(room)
        apply(to: room)
        return room
    }

    /// Changes between computed images and live 3D where the settings, the layout or the screen ask for it.
    private func updateKinds() {
        for (id, host) in hosts {
            let (shown, wanted) = ((host.room as? RealisticRoom)?.pack, pack(on: id))
            guard shown.map({ !$0.hasSameImages(as: wanted) }) ?? (wanted != nil) else { continue }
            let wasPaused = host.room.isPaused
            host.room.isPaused = true
            host.room = makeRoom(for: id)
            host.room.isPaused = wasPaused
            refreshZonesWhenLoaded(host.room)
        }
    }

    private func imagesChanged() {
        updateKinds()
        showRealisticStatus()
    }

    private func showRealisticStatus() {
        let status: RealisticStatus =
            if let progress = baker.progress {
                .computing(progress)
            } else if readyPack != nil {
                .ready
            } else if let failure = baker.failure {
                .failed(failure)
            } else {
                RealisticBaker.blender == nil ? .needsBlender : .available
            }
        if model.realistic != status { model.realistic = status }
    }

    private func dropClosedScenes() {
        for id in Array(hosts.keys) where desktop.window(for: id) == nil {
            hosts.removeValue(forKey: id)?.room.isPaused = true
        }
    }

    private func matchLamp(_ room: any DesktopRoom) {
        if let lampOverride, room.isLampOn != lampOverride { room.toggleLamp() }
    }

    private func refreshAmbience() {
        let resolved = settings.ambience.resolved(at: Date(), calendar: .current)
        guard resolved != ambience else { return }
        ambience = resolved
        lampOverride = nil
        for host in hosts.values { host.room.ambience = resolved }
        showLyrics()
        editor.scene?.ambience = resolved
    }

    private func layoutChanged(_ layout: RoomLayout, _ catalog: [AssetDescriptor]) {
        self.layout = layout
        updateKinds()
        showRealisticStatus()
        for case let room as RealisticRoom in hosts.values.map(\.room) { room.layout = layout }
        for case let scene as RoomScene in hosts.values.map(\.room) {
            scene.catalog = catalog
            scene.layout = layout
            refreshZonesWhenLoaded(scene)
        }
    }

    // MARK: Click zones

    private func refreshZonesWhenLoaded(_ room: any DesktopRoom) {
        setNeedsZoneRefresh()
        Task { [weak self, weak room] in
            await room?.waitUntilLoaded()
            self?.setNeedsZoneRefresh()
        }
    }

    /// Coalesced: dragging in the editor changes the layout on every mouse event.
    private func setNeedsZoneRefresh() {
        guard !zoneRefreshPending else { return }
        zoneRefreshPending = true
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                self.zoneRefreshPending = false
                self.zones.refresh()
            }
        }
    }

    private func clickZones(on screenID: String) -> [ClickZone] {
        guard let room = hosts[screenID]?.room, let size = desktop.window(for: screenID)?.frame.size else { return [] }
        let found: [ClickZone] = Hotspot.allCases.compactMap { hotspot in
            let (id, label) = switch hotspot {
            case .previous: ("previous", "Morceau précédent")
            case .next: ("next", "Morceau suivant")
            case .turntable: ("turntable", "Lecture ou pause")
            case .lamp: ("lamp", "Allumer ou éteindre la lampe")
            case .current: ("current", "Ouvrir le lecteur de musique")
            case .stack: ("stack", "Ouvrir le lecteur de musique (autres pochettes)")
            }
            return room.hotspotRect(hotspot, viewSize: size).map { (id: id, label: label, rect: $0) }
        }
        // Panels are ordered front one after the other: the smallest ends up on top where two overlap.
        return found.sorted { $0.rect.width * $0.rect.height > $1.rect.width * $1.rect.height }
    }

    private func clicked(_ zone: String, on screenID: String) {
        switch zone {
        case "previous": player.send(.previous)
        case "next": player.send(.next)
        case "turntable": player.send(.togglePlayPause)
        case "lamp":
            guard let isOn = hosts[screenID]?.room.isLampOn else { return }
            lampOverride = !isOn
            hosts.values.map(\.room).forEach(matchLamp)
        case "current", "stack": openPlayer()
        default: break
        }
    }

    /// The player of the current record, even after it quit; otherwise a followed one, preferably already running.
    private func openPlayer() {
        let followed = MusicPlayer.allCases.filter(settings.players.contains).map(\.bundleID)
        let running = followed.filter { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty }
        let candidates = [player.state.track?.sourceBundleID].compactMap { $0 } + running + followed
        let url = candidates.lazy.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.first
        guard let url else { return Self.log.notice("No music player to open") }
        openApplication(url)
    }

    // MARK: Player

    private func followQueue() {
        let isSeen = hosts.values.contains { !$0.room.isPaused }
        upcoming.follow(player.state.track, isActive: settings.showsUpcoming && isSeen)
        lyrics.follow(player.state.track, isActive: settings.showsLyrics && isSeen)
    }

    private func showLyrics() {
        if model.lyrics != lyrics.status { model.lyrics = lyrics.status }
        var display: LyricsDisplay?
        if case .found(let found) = lyrics.status {
            display = LyricsDisplay(
                lyrics: found, state: player.state, place: settings.lyricsPlace,
                isLight: ambience == .night || settings.transparentBackground)
        }
        for host in hosts.values {
            let shown = host.room.isPaused ? nil : display
            if host.lyrics != shown { host.lyrics = shown }
        }
    }

    private func showTracks() { hosts.values.forEach { apply(to: $0.room) } }

    private func apply(to room: any DesktopRoom) {
        var state = player.state
        if settings.showsUpcoming, let cover = upcoming.currentCover { state.track?.artwork = cover }
        // The queue knows what comes before; the last track played may be the next one, after going back.
        let isQueueKnown = settings.showsUpcoming && upcoming.isKnown
        room.apply(
            state: state, history: isQueueKnown ? upcoming.previous.map { [$0] } ?? [] : player.history,
            upcoming: settings.showsUpcoming ? upcoming.tracks : [])
    }

    private func playerChanged() {
        followQueue()
        showTracks()
        showLyrics()

        let followed = MusicPlayer.allCases.filter(settings.players.contains)
        let hasPlayer = settings.allowAllApps
            || followed.contains { !NSRunningApplication.runningApplications(withBundleIdentifier: $0.bundleID).isEmpty }
        let system = player as? SystemNowPlaying
        let isBroken = system?.isAdapterUnavailable ?? false
        let canControl = system?.isControllable ?? true
        // A record stays on the turntable after its player quits, but the menu must not offer to control it.
        let shown = hasPlayer && !isBroken ? player.state : PlaybackState()
        menu.playback = shown
        menu.canControl = canControl
        menu.statusLine =
            if isBroken {
                "Lecture indisponible sur ce macOS"
            } else if followed.isEmpty && !settings.allowAllApps {
                "Aucun lecteur suivi (voir Réglages)"
            } else if !hasPlayer {
                "Aucun lecteur ouvert"
            } else if shown.track == nil {
                "Lancez un morceau dans votre lecteur"
            } else if !canControl {
                "Commandes bloquées : autre lecture active"
            } else {
                nil
            }
    }

    @objc private func runningApplicationsChanged() { playerChanged() }

    @objc private func screensChanged() {
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                self.dropClosedScenes()
                self.updateKinds()
                self.setNeedsZoneRefresh()
            }
        }
    }

    // MARK: Settings

    private func push() {
        menu.settings = settings
        if model.settings != settings { model.settings = settings }
        (player as? SystemNowPlaying)?.allowAllApps = settings.allowAllApps
        (player as? SystemNowPlaying)?.players = settings.players
        desktop.isTransparent = settings.transparentBackground
        updateKinds()
        showRealisticStatus()
        for room in hosts.values.map(\.room) {
            room.framing = settings.framing
            (room as? RoomScene)?.transparentBackground = settings.transparentBackground
        }
        desktop.enabledDisplayIDs = settings.enabledDisplayIDs
        dropClosedScenes()
        zones.enabledDisplayIDs = settings.enabledDisplayIDs
        zones.isEnabled = settings.clickZonesEnabled
    }

    func shellSend(_ command: PlayerCommand) { player.send(command) }

    func shellUpdate(_ new: AppSettings) {
        settings = new
        do {
            try settingsStore.save(new)
        } catch {
            Self.log.error("Cannot save the settings: \(error.localizedDescription, privacy: .public)")
        }
        push()
        refreshAmbience()
        playerChanged()
        setNeedsZoneRefresh()
    }

    func shellArrangeRoom() {
        editor.show(store: layoutStore, ambience: ambience) { [weak self] layout, catalog in
            self?.layoutChanged(layout, catalog)
        }
    }

    func shellComputeRoom(_ start: Bool) {
        if start { baker.start(layout, catalog: EditorCatalog.descriptors()) } else { baker.cancel() }
    }

    func shellOpenSettings() {
        showRealisticStatus()
        settingsWindow.show()
    }

    @objc func openSettingsFromMenu() { shellOpenSettings() }

    func shellQuit() { NSApp.terminate(nil) }
}
