import Foundation

/// What the system reports as now playing, after diffs are merged.
struct Snapshot: Sendable, Equatable {
    var bundleID: String
    var parentBundleID: String?
    var title: String
    var artist: String
    var album: String
    var duration: TimeInterval?
    var elapsed: TimeInterval?
    var timestamp: Date?
    var rate: Double
    var isPlaying: Bool
    var artwork: Data?
}

/// Turns the raw output of the adapter's `stream --micros` command into snapshots.
struct StreamDecoder {
    private var pending = Data()
    private var payload: [String: Any]?

    /// One element per valid line; `nil` means nothing is playing.
    mutating func feed(_ data: Data) -> [Snapshot?] {
        pending.append(data)
        var snapshots: [Snapshot?] = []
        while let end = pending.firstIndex(of: UInt8(ascii: "\n")) {
            let line = Data(pending[pending.startIndex..<end])
            pending = Data(pending[pending.index(after: end)...])
            if merge(line) { snapshots.append(snapshot) }
        }
        return snapshots
    }

    private mutating func merge(_ line: Data) -> Bool {
        guard let message = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
            message["type"] as? String == "data",
            let update = message["payload"] as? [String: Any]
        else { return false }

        var merged: [String: Any] = [:]
        if message["diff"] as? Bool == true {
            guard let payload else { return false }
            merged = payload
        }
        for (key, value) in update {
            merged[key] = value is NSNull ? nil : value
        }
        payload = merged
        return true
    }

    private var snapshot: Snapshot? {
        payload.flatMap(Self.snapshot)
    }

    /// The output of `get --micros --bundle-id=…`: one entry for each matching client.
    static func clients(_ data: Data) -> [Snapshot] {
        let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] ?? []
        return list.compactMap(snapshot)
    }

    private static func snapshot(_ payload: [String: Any]) -> Snapshot? {
        guard let bundleID = payload["bundleIdentifier"] as? String,
            let title = payload["title"] as? String, !title.isEmpty
        else { return nil }

        func seconds(_ key: String) -> TimeInterval? {
            (payload[key] as? Double).map { $0 / 1_000_000 }
        }
        return Snapshot(
            bundleID: bundleID,
            parentBundleID: payload["parentApplicationBundleIdentifier"] as? String,
            title: title,
            artist: payload["artist"] as? String ?? "",
            album: payload["album"] as? String ?? "",
            duration: seconds("durationMicros"),
            elapsed: seconds("elapsedTimeMicros"),
            timestamp: seconds("timestampEpochMicros").map(Date.init(timeIntervalSince1970:)),
            rate: payload["playbackRate"] as? Double ?? 1,
            isPlaying: payload["playing"] as? Bool ?? false,
            artwork: (payload["artworkData"] as? String).flatMap { Data(base64Encoded: $0) }
        )
    }
}
