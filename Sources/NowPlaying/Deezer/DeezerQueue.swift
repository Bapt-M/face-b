import Foundation

/// The play queue that the Deezer application keeps on this Mac, in the storage of its web page.
///
/// It is an internal format: whenever it is not recognised, the queue is unknown and the app does without it.
struct DeezerQueue: Equatable, Sendable {
    var trackIDs: [String]
    var position: Int

    static let directory = URL.applicationSupportDirectory
        .appendingPathComponent("Deezer/Local Storage/leveldb", isDirectory: true)

    private struct Stored: Decodable {
        struct Metadata: Decodable { var queuePosition: Int }
        struct Item: Decodable {
            var playableType: String?
            var playableId: String
        }
        struct List: Decodable { var queueTrackList: [Item] }

        var localModificationDateMs: Double?
        var metadata: Metadata
        var trackList: List
    }

    /// Changes whenever Deezer writes something.
    static func stamp(of directory: URL = directory) -> Date? {
        let files = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey])
        return files?.filter { ["ldb", "log"].contains($0.pathExtension) }
            .compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }.max()
    }

    static func read(from directory: URL = directory) -> DeezerQueue? {
        // One entry per account: the latest is the one in use.
        let mark = Data("kmp.queue.".utf8)
        let stored = LevelDB.latest(in: directory) { $0.range(of: mark) != nil }.values
            .compactMap { $0.value.flatMap(text) }
            .compactMap { try? JSONDecoder().decode(Stored.self, from: Data($0.utf8)) }
            .max { ($0.localModificationDateMs ?? 0) < ($1.localModificationDateMs ?? 0) }
        guard let stored, stored.trackList.queueTrackList.indices.contains(stored.metadata.queuePosition) else { return nil }
        return DeezerQueue(
            // Only plain numbers ever reach an address.
            trackIDs: stored.trackList.queueTrackList.map { item in
                let isTrack = (item.playableType ?? "TRACK") == "TRACK"
                return isTrack && item.playableId.allSatisfy { $0.isASCII && $0.isNumber } ? item.playableId : ""
            },
            position: stored.metadata.queuePosition)
    }

    /// The first byte tells the encoding.
    private static func text(_ value: Data) -> String? {
        switch value.first {
        case 0: String(data: value.dropFirst(), encoding: .utf16LittleEndian)
        case 1: String(data: value.dropFirst(), encoding: .isoLatin1)
        default: nil
        }
    }
}
