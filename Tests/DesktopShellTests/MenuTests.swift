import AppKit
import FaceBCore
import Testing

@testable import DesktopShell

private func playback(_ title: String, playing: Bool) -> PlaybackState {
    PlaybackState(
        track: Track(id: "1", title: title, artist: "Artiste", album: "Album", sourceBundleID: "test"),
        isPlaying: playing)
}

@Test func menuStateWithoutTrack() {
    let state = MenuState(playback: PlaybackState())
    #expect(state.title == "Aucun morceau en cours")
    #expect(state.artist == nil)
    #expect(state.playPauseTitle == "Lecture/Pause")
    #expect(!state.transportEnabled)
    #expect(state.statusLine == nil)
}

@Test func menuStateWhilePlayingAndPaused() {
    let playing = MenuState(playback: playback("Chanson", playing: true))
    #expect(playing.title == "Chanson")
    #expect(playing.artist == "Artiste")
    #expect(playing.playPauseTitle == "Pause")
    #expect(playing.transportEnabled)
    #expect(MenuState(playback: playback("Chanson", playing: false)).playPauseTitle == "Lecture")
}

@Test func longTitlesAreTruncated() {
    let state = MenuState(playback: playback(String(repeating: "é", count: 100), playing: true))
    #expect(state.title.count == MenuState.maximumLineLength)
    #expect(state.title.hasSuffix("…"))
    let exact = String(repeating: "a", count: MenuState.maximumLineLength)
    #expect(MenuState.truncated(exact) == exact)
    #expect(MenuState.truncated("ab\ncd") == "ab cd")
}

@MainActor
private final class Recorder: DesktopShellDelegate {
    func shellComputeRoom(_ start: Bool) {}
    var commands: [PlayerCommand] = []
    var updates: [AppSettings] = []
    func shellSend(_ command: PlayerCommand) { commands.append(command) }
    func shellUpdate(_ settings: AppSettings) { updates.append(settings) }
    func shellArrangeRoom() {}
    func shellOpenSettings() {}
    func shellQuit() {}
}

@MainActor
private func click(_ title: String, in menu: NSMenu) {
    guard let index = menu.items.firstIndex(where: { $0.title == title }) else {
        Issue.record("missing menu item \(title)")
        return
    }
    menu.performActionForItem(at: index)
}

@MainActor
@Test func menuItemsReachTheDelegate() {
    _ = NSApplication.shared
    let recorder = Recorder()
    let controller = MenuBarController(delegate: recorder)
    controller.statusLine = "Aucun lecteur ouvert"
    controller.playback = playback("Chanson", playing: true)
    let titles = controller.menu.items.filter { !$0.isSeparatorItem }.map(\.title)
    #expect(titles == [
        "Chanson", "Artiste", "Aucun lecteur ouvert", "Précédent", "Pause", "Suivant",
        "Ambiance", "Cadrage", "Fond transparent", "Paroles", "Écrans", "Aménager…", "Réglages…", "Quitter",
    ])
    click("Suivant", in: controller.menu)
    click("Fond transparent", in: controller.menu)
    click("Paroles", in: controller.menu)
    #expect(recorder.commands == [.next])
    #expect(recorder.updates.map(\.transparentBackground) == [true, false])
    #expect(recorder.updates.map(\.showsLyrics) == [false, true])
}

@MainActor
private final class FakeLoginItem: LoginItem {
    struct Failure: Error {}
    var fails = false
    var status = LoginItemStatus.disabled
    func setEnabled(_ enabled: Bool) throws {
        if fails { throw Failure() }
        status = enabled ? .enabled : .disabled
    }
}

@MainActor
@Test func loginItemFailureKeepsSettingAndExplains() {
    let recorder = Recorder()
    let item = FakeLoginItem()
    item.fails = true
    let model = SettingsModel(settings: AppSettings(), delegate: recorder, loginItem: item)
    model.setLaunchAtLogin(true)
    #expect(!model.settings.launchAtLogin)
    #expect(model.loginMessage?.hasPrefix("Impossible d’activer") == true)
    #expect(recorder.updates.isEmpty)

    item.fails = false
    model.setLaunchAtLogin(true)
    #expect(model.settings.launchAtLogin)
    #expect(model.loginMessage == nil)
    #expect(recorder.updates.count == 1)
}
