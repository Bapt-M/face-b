import FaceBCore
import Foundation
import Testing
import os
@testable import NowPlaying

@MainActor
struct LyricsFinderTests {
    private final class Server: Sendable {
        let asked = OSAllocatedUnfairLock(initialState: [URL]())
        let answer: @Sendable (URL, Int) throws -> String?

        init(_ answer: @escaping @Sendable (URL, Int) throws -> String?) { self.answer = answer }

        var count: Int { asked.withLock { $0.count } }

        func fetch(_ url: URL) throws -> Data? {
            let count = asked.withLock { $0.append(url); return $0.count }
            return try answer(url, count).map { Data($0.utf8) }
        }
    }

    private func finder(_ server: Server, delay: Duration = .zero) -> LyricsFinder {
        LyricsFinder(fetch: { try server.fetch($0) }, delay: delay, retryDelay: .milliseconds(20))
    }

    private func track(_ title: String, _ artist: String = "Artiste", duration: Double? = 200.4) -> Track {
        Track(id: title, title: title, artist: artist, album: "Album", duration: duration, sourceBundleID: "x")
    }

    private func settle(_ finder: LyricsFinder, until done: (LyricsStatus) -> Bool) async {
        for _ in 0..<400 where !done(finder.status) { try? await Task.sleep(for: .milliseconds(5)) }
    }

    private func isOver(_ status: LyricsStatus) -> Bool { status != .searching && status != .idle }

    private nonisolated static func record(_ words: String, duration: Double = 200, title: String = "Titre") -> String {
        #"{"trackName": "\#(title)", "artistName": "Artiste", "duration": \#(duration), "syncedLyrics": "[00:01.00]\#(words)"}"#
    }

    @Test func exactMatchNeedsOneRequest() async {
        let server = Server { _, _ in Self.record("mots") }
        let finder = finder(server)
        finder.follow(track("Moi + toi & l'été"), isActive: true)
        #expect(finder.status == .searching)
        await settle(finder, until: isOver)
        #expect(finder.status == Lyrics(lrc: "[00:01]mots").map(LyricsStatus.found))
        #expect(server.asked.withLock { $0.map(\.absoluteString) } == [
            "https://lrclib.net/api/get?artist_name=Artiste&duration=200&track_name=Moi%20%2B%20toi%20%26%20l%27%C3%A9t%C3%A9",
        ])
        // Known from now on, even after the desktop was covered.
        finder.follow(track("Moi + toi & l'été"), isActive: false)
        #expect(finder.status == .idle)
        finder.follow(track("Moi + toi & l'été"), isActive: true)
        #expect(isOver(finder.status))
        #expect(server.count == 1)
    }

    @Test func searchKeepsTheVersionOfTheSameLength() async {
        let server = Server { url, _ in
            guard url.path.hasSuffix("search") else { return nil }
            return "[" + [
                Self.record("trop long", duration: 370), Self.record("autre", title: "Rien à voir"),
                Self.record("bon", duration: 202), #"{"trackName": "Titre", "artistName": "Artiste", "duration": 200, "syncedLyrics": null}"#,
            ].joined(separator: ",") + "]"
        }
        let finder = finder(server)
        finder.follow(track("Titre (feat. Ami) [Remix]", "Artiste, Ami"), isActive: true)
        await settle(finder, until: isOver)
        #expect(finder.status == Lyrics(lrc: "[00:01]bon").map(LyricsStatus.found))
        #expect(server.asked.withLock { $0.last?.query() } == "artist_name=Artiste&track_name=Titre")
    }

    @Test func otherVersionsAreRefused() async {
        let server = Server { url, _ in url.path.hasSuffix("search") ? "[\(Self.record("non", duration: 250))]" : nil }
        let finder = finder(server)
        finder.follow(track("Titre"), isActive: true)
        await settle(finder, until: isOver)
        #expect(finder.status == .missing)
        finder.follow(nil, isActive: true)
        finder.follow(track("Titre"), isActive: true)
        #expect(finder.status == .missing)
        #expect(server.count == 2)
    }

    @Test func failuresAreTriedAgain() async {
        let server = Server { _, count in
            if count == 1 { throw URLError(.notConnectedToInternet) }
            return Self.record("mots")
        }
        let finder = finder(server)
        var seen: [LyricsStatus] = []
        finder.onChange = { seen.append(finder.status) }
        finder.follow(track("Titre"), isActive: true)
        await settle(finder) { if case .found = $0 { true } else { false } }
        #expect(seen.prefix(2) == [.searching, .unreachable])
        #expect(seen.count == 3 && server.count == 2)
    }

    @Test func nothingIsAskedWhenOffHiddenOrSkipping() async {
        let server = Server { _, _ in Self.record("mots") }
        let finder = finder(server, delay: .milliseconds(50))
        finder.follow(track("Titre"), isActive: false)
        finder.follow(track("", ""), isActive: true)
        #expect(finder.status == .idle)
        for title in ["a", "b", "c"] { finder.follow(track(title), isActive: true) }
        await settle(finder, until: isOver)
        #expect(server.asked.withLock { $0.map { $0.query()?.hasSuffix("track_name=c") } } == [true])
    }

    @Test func mainNames() {
        #expect(LyricsFinder.mainTitle("Titre - Remastered 2011") == "Titre")
        #expect(LyricsFinder.mainTitle("(Entre) parenthèses") == "(Entre) parenthèses")
        #expect(LyricsFinder.mainArtist("AC/DC") == "AC/DC")
        #expect(LyricsFinder.mainArtist("Un feat. Deux") == "Un")
    }
}
