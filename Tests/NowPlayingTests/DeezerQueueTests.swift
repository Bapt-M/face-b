import FaceBCore
import Foundation
import Testing
@testable import NowPlaying

struct DeezerQueueTests {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func varint(_ value: Int) -> [UInt8] {
        var value = value, out: [UInt8] = []
        while value >= 0x80 { out.append(UInt8(value & 0x7F) | 0x80); value >>= 7 }
        return out + [UInt8(value)]
    }

    private func little(_ value: Int, _ size: Int) -> [UInt8] { (0..<size).map { UInt8(value >> ($0 * 8) & 0xFF) } }

    /// A log file with one batch per entry, cut in fragments like the real ones.
    private func log(_ entries: [(key: String, value: [UInt8]?)], first: Int = 1) -> Data {
        var out: [UInt8] = []
        for (i, entry) in entries.enumerated() {
            let key = Array(entry.key.utf8)
            var record = little(first + i, 8) + little(1, 4)
            record += [entry.value == nil ? 0 : 1] + varint(key.count) + key
            if let value = entry.value { record += varint(value.count) + value }
            var isFirst = true
            while true {
                let left = 32768 - out.count % 32768
                if left < 7 { out += [UInt8](repeating: 0, count: left); continue }
                let size = min(left - 7, record.count), isLast = size == record.count
                out += [0, 0, 0, 0] + little(size, 2) + [isFirst ? (isLast ? 1 : 2) : (isLast ? 4 : 3)] + record.prefix(size)
                record.removeFirst(size)
                isFirst = false
                if isLast { break }
            }
        }
        return Data(out)
    }

    private func block(_ entries: [([UInt8], [UInt8])]) -> [UInt8] {
        entries.flatMap { varint(0) + varint($0.0.count) + varint($0.1.count) + $0.0 + $0.1 } + little(0, 4) + little(1, 4)
    }

    private func table(_ key: String, _ value: [UInt8], sequence: Int) -> Data {
        let raw = block([(Array(key.utf8) + little(sequence << 8 | 1, 8), value)])
        // Stored as one long literal.
        let data = varint(raw.count) + [61 << 2] + little(raw.count - 1, 2) + raw
        var file = data + [1, 0, 0, 0, 0]
        let index = block([([0xFF], varint(0) + varint(data.count))]), start = file.count
        file += index + [0, 0, 0, 0, 0]
        var footer = varint(0) + varint(0) + varint(start) + varint(index.count)
        footer += [UInt8](repeating: 0, count: 48 - footer.count)
        return Data(file + footer)
    }

    private func json(_ ids: [String], _ position: Int, date: Int = 1) -> String {
        let items = ids.map { #"{"playableType":"TRACK","playableId":"\#($0)"}"# }.joined(separator: ",")
        return #"{"localModificationDateMs":\#(date),"metadata":{"queuePosition":\#(position)},"trackList":{"queueTrackList":[\#(items)]}}"#
    }

    private func latin(_ text: String) -> [UInt8] { [1] + Array(text.utf8) }

    private let key = "_https://www.deezer.com\u{0}\u{1}kmp.queue.42"

    @Test func snappyCopies() {
        // "abcd", then a copy of 8 from 4 back, then "!".
        #expect(Snappy.decompress([13, 3 << 2, 97, 98, 99, 100, 4 << 2 | 1, 4, 0, 33]) == Array("abcdabcdabcd!".utf8))
        #expect(Snappy.decompress([13, 3 << 2, 97, 98]) == nil)
        #expect(Snappy.decompress([4, 1, 9]) == nil)
        #expect(Snappy.decompress([]) == nil)
    }

    @Test func latestValueWins() throws {
        let folder = try folder()
        let long = (0..<3000).map(String.init)
        try table(key, latin(json(["1", "2"], 0)), sequence: 5).write(to: folder.appendingPathComponent("1.ldb"))
        #expect(DeezerQueue.read(from: folder) == DeezerQueue(trackIDs: ["1", "2"], position: 0))
        try log([("other", [1, 2]), (key, latin(json(long, 7)))], first: 6).write(to: folder.appendingPathComponent("2.log"))
        #expect(DeezerQueue.read(from: folder) == DeezerQueue(trackIDs: long, position: 7))
        try log([(key, nil)], first: 9).write(to: folder.appendingPathComponent("3.log"))
        #expect(DeezerQueue.read(from: folder) == nil)
    }

    @Test func readsWideTextAndSkipsWhatIsNotATrack() throws {
        let folder = try folder()
        let wide = [0] + Array(json(["1", "../é", "3"], 1).data(using: .utf16LittleEndian)!)
        try log([(key, wide)]).write(to: folder.appendingPathComponent("1.log"))
        #expect(DeezerQueue.read(from: folder) == DeezerQueue(trackIDs: ["1", "", "3"], position: 1))
    }

    @Test func damagedFilesAreIgnored() throws {
        let folder = try folder()
        #expect(DeezerQueue.read(from: folder.appendingPathComponent("missing")) == nil)
        try Data((0..<500).map { UInt8(truncatingIfNeeded: $0 &* 73) }).write(to: folder.appendingPathComponent("1.ldb"))
        try Data((0..<500).map { UInt8(truncatingIfNeeded: $0 &* 31) }).write(to: folder.appendingPathComponent("2.log"))
        try log([(key, latin(json(["1"], 4)))]).write(to: folder.appendingPathComponent("3.log"))
        #expect(DeezerQueue.read(from: folder) == nil)
        var file = table(key, latin(json(["1", "2"], 0)), sequence: 5)
        for i in stride(from: 0, to: file.count, by: 7) {
            file[i] ^= 0xFF
            LevelDB.readTable([UInt8](file)) { _, _, _ in }
        }
    }
}

@MainActor
struct UpcomingTracksTests {
    private func track(_ title: String, _ artist: String = "A", source: String = MusicPlayer.deezer.bundleID) -> Track {
        Track(id: title, title: title, artist: artist, album: "", sourceBundleID: source)
    }

    private final class Box: @unchecked Sendable {
        var queue: DeezerQueue?
        var asked: [String] = []
        let lock = NSLock()
        init(_ queue: DeezerQueue?) { self.queue = queue }
    }

    private func make(_ box: Box, coverHost: String = "cdn-images.dzcdn.net") -> UpcomingTracks {
        UpcomingTracks(readQueue: { box.queue }, stamp: { nil }) { url in
            box.lock.withLock { box.asked.append(url.absoluteString) }
            if url.host() == "api.deezer.com" {
                let id = url.lastPathComponent
                if id == "404" { return nil }
                return Data(#"{"title":"T\#(id)","artist":{"name":"A"},"album":{"title":"B","cover_xl":"https://\#(coverHost)/\#(id).jpg"}}"#.utf8)
            }
            return Data(url.lastPathComponent.utf8)
        }
    }

    private func settle(_ isDone: () -> Bool) async {
        for _ in 0..<200 where !isDone() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func givesTheNextOnesWithTheirCovers() async {
        let box = Box(DeezerQueue(trackIDs: (0..<20).map(String.init), position: 3))
        let upcoming = make(box)
        upcoming.follow(track("T3 (Radio Edit)"), isActive: true)
        await settle { !upcoming.tracks.isEmpty }
        #expect(upcoming.tracks.map(\.title) == (4..<11).map { "T\($0)" })
        #expect(upcoming.tracks.first?.artwork == Data("4.jpg".utf8))
        #expect(upcoming.currentCover == Data("3.jpg".utf8))
        // Next track, before Deezer saved its queue.
        upcoming.follow(track("T4"), isActive: true)
        #expect(upcoming.tracks.first?.title == "T5")
        #expect(upcoming.currentCover == Data("4.jpg".utf8))
        await settle { upcoming.tracks.last?.title == "T11" }
        #expect(upcoming.tracks.map(\.title) == (5..<12).map { "T\($0)" })
        upcoming.follow(nil, isActive: true)
        #expect(upcoming.tracks.isEmpty)
    }

    @Test func previousFollowsTheQueue() async {
        let box = Box(DeezerQueue(trackIDs: (0..<20).map(String.init), position: 3))
        let upcoming = make(box)
        upcoming.follow(track("T3"), isActive: true)
        await settle { upcoming.isKnown }
        #expect(upcoming.previous?.title == "T2" && upcoming.previous?.artwork == Data("2.jpg".utf8))
        // Going back, before Deezer saved its queue: right at once, and still right after reading.
        upcoming.follow(track("T2"), isActive: true)
        #expect(upcoming.previous?.title == "T1" && upcoming.tracks.first?.title == "T3")
        await settle { upcoming.tracks.count == 7 }
        #expect(upcoming.previous?.title == "T1" && upcoming.tracks.first?.title == "T3")
        box.queue?.position = 0
        upcoming.follow(track("T0"), isActive: true)
        await settle { upcoming.isKnown && upcoming.previous == nil }
        #expect(upcoming.previous == nil && upcoming.isKnown && upcoming.tracks.first?.title == "T1")
    }

    @Test func severalSkipsBeforeDeezerSaves() async {
        let box = Box(DeezerQueue(trackIDs: (0..<20).map(String.init), position: 3))
        let upcoming = make(box)
        upcoming.follow(track("T3"), isActive: true)
        await settle { upcoming.isKnown }
        upcoming.follow(track("T9"), isActive: true)
        #expect(upcoming.previous?.title == "T8" && upcoming.tracks.map(\.title) == ["T10"])
        await settle { upcoming.tracks.count == 7 }
        #expect(upcoming.previous?.title == "T8" && upcoming.tracks.map(\.title) == (10..<17).map { "T\($0)" })
    }

    @Test func unreadableTrackKeepsItsPlace() async {
        let box = Box(DeezerQueue(trackIDs: ["1", "404", "", "4"], position: 0))
        let upcoming = make(box)
        upcoming.follow(track("T1"), isActive: true)
        await settle { upcoming.isKnown }
        #expect(upcoming.tracks.map(\.title) == ["", "", "T4"])
    }

    @Test func coversOfAnotherQueueDoNotStay() async {
        let box = Box(DeezerQueue(trackIDs: ["1", "2", "3"], position: 1))
        let upcoming = make(box)
        upcoming.follow(track("T2"), isActive: true)
        await settle { upcoming.isKnown }
        upcoming.follow(track("Elsewhere"), isActive: true)
        #expect(upcoming.currentCover == nil)
        await settle { !upcoming.isKnown }
        #expect(!upcoming.isKnown && upcoming.tracks.isEmpty && upcoming.previous == nil)
    }

    @Test func otherPlayersAndUnknownQueuesGiveNothing() async {
        let box = Box(DeezerQueue(trackIDs: ["1", "2"], position: 0))
        let upcoming = make(box)
        upcoming.follow(track("T1", source: "com.spotify.client"), isActive: true)
        upcoming.follow(track("T1"), isActive: false)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(box.asked.isEmpty && upcoming.tracks.isEmpty)
        upcoming.follow(track("Elsewhere"), isActive: true)
        await settle { box.asked.count >= 4 }
        #expect(upcoming.tracks.isEmpty)
    }

    @Test func coversComeFromDeezerOnly() async {
        let box = Box(DeezerQueue(trackIDs: ["1", "2"], position: 0))
        let upcoming = make(box, coverHost: "dzcdn.net.example.com")
        upcoming.follow(track("T1"), isActive: true)
        await settle { !upcoming.tracks.isEmpty }
        #expect(upcoming.tracks.map(\.artwork) == [nil])
        #expect(box.asked.allSatisfy { $0.hasPrefix("https://api.deezer.com/track/") })
    }

    @Test func comparesVersions() {
        #expect(UpcomingTracks.isSame(track("Dove (T&F vs Moltosugo Radio Mix)", "Moony"), track("Dove ( I'll Be Loving You ) (Radio Edit)", "Moony")))
        #expect(!UpcomingTracks.isSame(track("Dove", "Moony"), track("Dove", "Else")))
        #expect(!UpcomingTracks.isSame(track("One", "Moony"), track("Two", "Moony")))
    }
}
