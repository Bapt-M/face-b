import Foundation
@testable import NowPlaying

let deezer = "com.deezer.deezer-desktop"
let cover = Data([0xFF, 0xD8, 0xFF, 0xE0])
let start = Date(timeIntervalSince1970: 1_800_000_000)

/// One line of `stream --micros` output.
func line(_ payload: [String: Any], diff: Bool = false) -> String {
    let object: [String: Any] = ["type": "data", "diff": diff, "payload": payload]
    let data = try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    return String(decoding: data, as: UTF8.self) + "\n"
}

func song(
    _ title: String, source: String = deezer, playing: Bool = true, elapsed: Double = 10, at: Date = start
) -> [String: Any] {
    [
        "bundleIdentifier": source, "playing": playing, "title": title,
        "artist": "Artist", "album": "Album", "durationMicros": 200_000_000,
        "elapsedTimeMicros": elapsed * 1_000_000,
        "timestampEpochMicros": at.timeIntervalSince1970 * 1_000_000,
        "playbackRate": playing ? 1 : 0, "uniqueIdentifier": 42,
    ]
}

/// Decoder and model wired as `SystemNowPlaying` wires them.
struct Pipeline {
    var decoder = StreamDecoder()
    var model = NowPlayingModel()

    mutating func feed(_ text: String, now: Date = start) {
        for snapshot in decoder.feed(Data(text.utf8)) {
            model.apply(snapshot, now: now)
        }
    }

    var title: String? { model.state.track?.title }
    var history: [String] { model.history.map(\.title) }
}
