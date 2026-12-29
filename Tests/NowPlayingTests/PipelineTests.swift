import FaceBCore
import Foundation
import Testing

@testable import NowPlaying

@Test func fullMessageFillsTheState() {
    var p = Pipeline()
    p.feed(line(song("One")))
    let state = p.model.state
    #expect(state.track?.title == "One")
    #expect(state.track?.artist == "Artist")
    #expect(state.track?.album == "Album")
    #expect(state.track?.duration == 200)
    #expect(state.track?.sourceBundleID == deezer)
    #expect(state.isPlaying)
    #expect(state.elapsed == 10)
    #expect(state.timestamp == start)
}

@Test func diffUpdatesOnlyChangedFieldsAndNullRemovesThem() {
    var p = Pipeline()
    p.feed(line(song("One")))
    p.feed(line(["elapsedTimeMicros": 50_000_000, "durationMicros": NSNull()], diff: true))
    #expect(p.title == "One")
    #expect(p.model.state.elapsed == 50)
    #expect(p.model.state.track?.duration == nil)
}

@Test func diffWithoutAPreviousFullMessageIsIgnored() {
    var p = Pipeline()
    p.feed(line(["playing": true], diff: true))
    #expect(p.model.state.track == nil)
}

@Test func lateArtworkUpdatesTheSameTrackWithoutHistory() {
    var p = Pipeline()
    p.feed(line(song("One")))
    p.feed(line(song("Two")))
    let id = p.model.state.track?.id
    p.feed(line(["artworkData": cover.base64EncodedString(), "uniqueIdentifier": 43], diff: true))
    #expect(p.model.state.track?.artwork == cover)
    #expect(p.model.state.track?.id == id)
    #expect(p.history == ["One"])
}

@Test func artworkSurvivesAFullMessageWithoutIt() {
    var p = Pipeline()
    var payload = song("One")
    payload["artworkData"] = cover.base64EncodedString()
    p.feed(line(payload))
    p.feed(line(song("One")))
    #expect(p.model.state.track?.artwork == cover)
}

@Test func pauseFreezesThePositionEvenIfElapsedTimeIsStale() {
    var p = Pipeline()
    p.feed(line(song("One")))
    p.feed(line(["playing": false], diff: true), now: start + 30)
    #expect(!p.model.state.isPlaying)
    #expect(p.model.state.position(at: start + 100) == 40)

    p.feed(line(["playing": true], diff: true), now: start + 90)
    #expect(p.model.state.position(at: start + 95) == 45)
}

@Test func freshElapsedTimeFromTheSourceWins() {
    var p = Pipeline()
    p.feed(line(song("One")))
    p.feed(line(song("One", playing: false, elapsed: 70, at: start + 60)), now: start + 61)
    #expect(p.model.state.position(at: start + 100) == 70)
}

@Test func otherAppKeepsTheRecordPaused() {
    var p = Pipeline()
    p.feed(line(song("One")))
    p.feed(line(song("Video", source: "com.google.Chrome")), now: start + 5)
    #expect(p.title == "One")
    #expect(!p.model.state.isPlaying)
    #expect(p.model.state.position(at: start + 100) == 15)
    #expect(p.history.isEmpty)
}

@Test func nothingPlayingKeepsTheRecordPaused() {
    var p = Pipeline()
    p.feed(line(song("One")))
    p.feed(line([:]))
    #expect(p.title == "One")
    #expect(!p.model.state.isPlaying)
}

@Test(arguments: ["com.deezer.deezer-desktop", "com.spotify.client", "com.apple.Music"])
func musicPlayersAreAcceptedOnceTheirSwitchIsOn(source: String) {
    var p = Pipeline()
    p.model.players = Set(MusicPlayer.allCases)
    p.feed(line(song("One", source: source)))
    #expect(p.title == "One")
}

@Test func otherAppsNeedAllowAllApps() {
    var p = Pipeline()
    p.feed(line(song("Video", source: "org.videolan.vlc")))
    #expect(p.title == nil)
    p.model.allowAllApps = true
    p.model.refresh(now: start)
    #expect(p.title == "Video")
    p.model.allowAllApps = false
    p.model.refresh(now: start)
    #expect(p.title == nil)
}

@Test func historyIsMostRecentFirstAndLimitedToFive() {
    var p = Pipeline()
    for n in 1...7 { p.feed(line(song("\(n)"))) }
    #expect(p.title == "7")
    #expect(p.history == ["6", "5", "4", "3", "2"])
}

@Test func goingBackShowsWhatCameBefore() {
    var p = Pipeline()
    for title in ["A", "B", "C", "B"] { p.feed(line(song(title))) }
    #expect(p.title == "B")
    #expect(p.history == ["A"])
}

@Test func historyNeverHoldsTheCurrentTrackNorDuplicates() {
    var p = Pipeline()
    for title in ["A", "B", "C", "A"] { p.feed(line(song(title))) }
    #expect(p.title == "A")
    #expect(p.history == ["C", "B"])
}

@Test func sameTitleFromAnotherSourceIsAnotherTrack() {
    var p = Pipeline()
    p.model.players = [.deezer, .spotify]
    p.feed(line(song("One")))
    p.feed(line(song("One", source: "com.spotify.client")))
    #expect(p.history == ["One"])
}

@Test func malformedLinesAreSkipped() {
    var p = Pipeline()
    p.feed("not json\n{\"type\":\"data\"}\n[1]\n\n" + line(song("One")))
    #expect(p.title == "One")
    p.feed("{\"type\":\"data\",\"diff\":true,\"payload\":\n")
    #expect(p.title == "One")
    #expect(p.model.state.isPlaying)
}

@Test func lineSplitAcrossReadsIsReassembled() {
    var decoder = StreamDecoder()
    var payload = song("Été")
    payload["artworkData"] = cover.base64EncodedString()
    let bytes = Array(line(payload).utf8)
    var snapshots: [Snapshot?] = []
    for start in stride(from: 0, to: bytes.count, by: 3) {
        snapshots += decoder.feed(Data(bytes[start..<min(start + 3, bytes.count)]))
    }
    #expect(snapshots.count == 1)
    #expect(snapshots.first??.title == "Été")
    #expect(snapshots.first??.artwork == cover)
}

private func video(_ source: String, parent: String? = nil) -> String {
    var payload = song("Video", source: source)
    payload["parentApplicationBundleIdentifier"] = parent
    return line(payload)
}

@Test(arguments: [
    "com.apple.Safari", "com.apple.WebKit.GPU", "com.apple.Safari.WebApp.1234", "com.google.Chrome",
    "com.google.Chrome.app.abc", "org.mozilla.firefox", "com.microsoft.edgemac", "company.thebrowser.Browser",
    "com.brave.Browser", "com.operasoftware.Opera", "com.vivaldi.Vivaldi", "com.kagi.kagimacOS",
])
func browsersAreIgnoredEvenWithAllApps(browser: String) {
    var p = Pipeline()
    p.model.allowAllApps = true
    p.feed(video(browser))
    #expect(p.title == nil)
    #expect(!p.model.isControllable)
}

@Test func theParentIdentifierIsCheckedToo() {
    var p = Pipeline()
    p.model.allowAllApps = true
    p.feed(video("com.apple.WebKit.GPU", parent: "com.apple.Safari"))
    p.feed(video("com.example.helper", parent: "com.google.Chrome"))
    #expect(p.title == nil)
    p.feed(video("com.deezer.deezer-desktop.helper", parent: deezer))
    #expect(p.title == "Video")
    #expect(p.model.state.track?.sourceBundleID == deezer)
}

@Test func aBrowserVideoBetweenTwoDeezerReportsKeepsTheRecord() {
    var p = Pipeline()
    p.feed(line(song("One")))
    p.feed(video("com.apple.WebKit.GPU", parent: "com.apple.Safari"), now: start.addingTimeInterval(5))
    #expect(p.title == "One")
    #expect(!p.model.isControllable)
    #expect(!p.model.state.isPlaying)
    #expect(p.model.state.elapsed == 15)

    p.feed(line(song("One", elapsed: 40, at: start.addingTimeInterval(20))))
    #expect(p.model.isControllable)
    #expect(p.model.state.isPlaying)
    #expect(p.model.state.elapsed == 40)
    #expect(p.history.isEmpty)
}

@Test func spotifyIsIgnoredUntilItsSwitchIsOn() {
    var p = Pipeline()
    p.feed(line(song("One", source: "com.spotify.client")))
    #expect(p.title == nil)
    p.model.players.insert(.spotify)
    p.model.refresh(now: start)
    #expect(p.title == "One")
    p.model.players.remove(.spotify)
    p.model.refresh(now: start)
    #expect(p.title == nil)
}
