import FaceBCore
import Foundation
import Testing

@Suite struct LyricsTests {
    @Test func readsTheUsualFormat() throws {
        let lyrics = try #require(Lyrics(lrc: """
            [ar:Artiste]
            [00:12.50] Première ligne
            [00:15.00]

            [01:02.250]<01:02.25> Avec <01:03.00> des mots
            pas de temps
            """))
        #expect(lyrics.lines == [
            .init(time: 12.5, text: "Première ligne"), .init(time: 15, text: ""),
            .init(time: 62.25, text: "Avec des mots"),
        ])
    }

    @Test func repeatedLinesAreSortedAndWindowsNewLinesWork() throws {
        let lyrics = try #require(Lyrics(lrc: "[00:01.00][00:30]Refrain\r\n[00:10:50]Couplet\r\n"))
        #expect(lyrics.lines.map(\.time) == [1, 10.5, 30])
        #expect(lyrics.lines.map(\.text) == ["Refrain", "Couplet", "Refrain"])
    }

    @Test func offsetMovesTheLines() {
        #expect(Lyrics(lrc: "[offset:+500]\n[00:02.00]A\n[00:00.10]B")?.lines.map(\.time) == [0, 1.5])
        #expect(Lyrics(lrc: "[offset: -500]\n[00:02.00]A")?.lines.map(\.time) == [2.5])
    }

    @Test func nothingToSingGivesNothing() {
        for text in ["", "sans temps", "[00:01.00]", "[ti:Titre]\n[00:01.00] "] { #expect(Lyrics(lrc: text) == nil) }
    }

    @Test func followsThePlayback() throws {
        let lyrics = try #require(Lyrics(lrc: "[00:10]A\n[00:20]B\n[00:30]C"))
        #expect(lyrics.index(at: 9.9) == nil)
        #expect(lyrics.index(at: 10) == 0)
        #expect(lyrics.index(at: 500) == 2)
        let start = Date(timeIntervalSinceReferenceDate: 0)
        var state = PlaybackState(isPlaying: true, elapsed: 12, timestamp: start, rate: 2)
        let changes = lyrics.changes(in: state, after: start)
        #expect(changes.map { ($0.timeIntervalSince(start) * 100).rounded() / 100 } == [4.02, 9.02])
        #expect(changes.map { lyrics.index(at: state.position(at: $0)) } == [1, 2])
        state.isPlaying = false
        #expect(lyrics.changes(in: state, after: start).isEmpty)
    }

    @Test func placesStayOnTheScreen() throws {
        #expect(LyricsPlace(x: -3, y: 9) == LyricsPlace(x: 0.13, y: 0.88))
        #expect(LyricsPlace(x: .nan, y: 0.5).x == 0.5)
        let read = try JSONDecoder().decode(LyricsPlace.self, from: Data(#"{"x": 7, "y": 0.5}"#.utf8))
        #expect(read == LyricsPlace(x: 0.87, y: 0.5))
    }

    @Test func eachFramingKeepsItsPlace() throws {
        var settings = AppSettings()
        #expect(!settings.showsLyrics)
        settings.framing = .close
        settings.lyricsPlace = LyricsPlace(x: 0.4, y: 0.6)
        settings.framing = .mid
        #expect(settings.lyricsPlace == .standard(.mid))
        let read = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(read == settings)
        #expect(read.lyricsPlaces == [.close: LyricsPlace(x: 0.4, y: 0.6)])
        let old = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"framing": "wide"}"#.utf8))
        #expect(!old.showsLyrics && old.lyricsPlaces.isEmpty)
    }

    @Test func everyDecorKeepsItsView() throws {
        var settings = AppSettings(framing: .television)
        settings.lyricsPlace = LyricsPlace(x: 0.4, y: 0.4)
        settings.use(.desk)
        #expect(settings.framing == .near && settings.lyricsPlace == .standard(.near, in: .desk))
        settings.framing = .mid
        settings = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        settings.use(.salon)
        #expect(settings.framing == .television && settings.lyricsPlace == LyricsPlace(x: 0.4, y: 0.4))
        settings.use(.desk)
        #expect(settings.framing == .mid)
    }
}
