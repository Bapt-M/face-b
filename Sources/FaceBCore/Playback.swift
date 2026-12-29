import Foundation

public struct Track: Sendable, Equatable {
    public var id: String
    public var title: String
    public var artist: String
    public var album: String
    public var duration: TimeInterval?
    public var artwork: Data?
    public var sourceBundleID: String

    public init(
        id: String,
        title: String,
        artist: String,
        album: String,
        duration: TimeInterval? = nil,
        artwork: Data? = nil,
        sourceBundleID: String
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
        self.artwork = artwork
        self.sourceBundleID = sourceBundleID
    }
}

public struct PlaybackState: Sendable, Equatable {
    public var track: Track?
    public var isPlaying: Bool
    public var elapsed: TimeInterval
    public var timestamp: Date
    public var rate: Double

    public init(
        track: Track? = nil,
        isPlaying: Bool = false,
        elapsed: TimeInterval = 0,
        timestamp: Date = Date(),
        rate: Double = 1
    ) {
        self.track = track
        self.isPlaying = isPlaying
        self.elapsed = elapsed
        self.timestamp = timestamp
        self.rate = rate
    }

    public func position(at date: Date) -> TimeInterval {
        let advance = isPlaying ? date.timeIntervalSince(timestamp) * rate : 0
        let position = max(0, elapsed + advance)
        guard let duration = track?.duration else { return position }
        return min(position, max(0, duration))
    }
}

public enum PlayerCommand: Sendable, Equatable {
    case play
    case pause
    case togglePlayPause
    case next
    case previous
    case seek(TimeInterval)
}

@MainActor
public protocol NowPlayingProviding: AnyObject {
    var state: PlaybackState { get }
    /// Most recent first, excludes the current track, at most 5 entries.
    var history: [Track] { get }
    var onChange: (() -> Void)? { get set }
    func start()
    func stop()
    func send(_ command: PlayerCommand)
}
