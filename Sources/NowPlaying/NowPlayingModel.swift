import FaceBCore
import Foundation

/// Decides which snapshots become the record on the turntable.
struct NowPlayingModel {
    static let historyLimit = 5

    var allowAllApps = false
    var players: Set<MusicPlayer> = [.deezer]
    private(set) var state = PlaybackState()
    private(set) var history: [Track] = []
    /// Whether the app that currently receives media commands is the one we show.
    private(set) var isControllable = false

    private var latest: Snapshot?
    private var reported: (elapsed: TimeInterval?, timestamp: Date?)

    /// What the system reports as now playing, which is also what receives the commands.
    mutating func apply(_ snapshot: Snapshot?, now: Date) {
        latest = snapshot
        refresh(now: now)
    }

    /// Re-evaluates the latest snapshot, for instance after the followed players changed.
    /// When another application holds the now playing slot, the record stays, paused until
    /// `applyOwn` says what the followed player is doing.
    mutating func refresh(now: Date) {
        if let track = state.track, !isAllowed([track.sourceBundleID]) {
            state = PlaybackState()
            reported = (nil, nil)
        }
        history = history.filter { isAllowed([$0.sourceBundleID]) }
        guard let snapshot = latest, let source = source(of: snapshot) else {
            isControllable = false
            pause(now: now)
            return
        }
        isControllable = true
        show(snapshot, from: source, now: now)
    }

    /// The state read from a followed player that does not hold the slot; `nil` when it cannot be read.
    mutating func applyOwn(_ snapshot: Snapshot?, now: Date) {
        guard !isControllable else { return }
        if let snapshot, let source = source(of: snapshot) {
            show(snapshot, from: source, now: now)
        } else {
            pause(now: now)
        }
    }

    /// Nothing can be read any more.
    mutating func lose(now: Date) {
        latest = nil
        isControllable = false
        pause(now: now)
    }

    private mutating func show(_ snapshot: Snapshot, from source: String, now: Date) {
        // Identifiers reported by players can change, so they are not used.
        let id = [source, snapshot.title, snapshot.artist, snapshot.album].joined(separator: "\u{1F}")
        let previous = state.track
        let isSameTrack = previous?.id == id
        let track = Track(
            id: id, title: snapshot.title, artist: snapshot.artist, album: snapshot.album,
            duration: snapshot.duration,
            artwork: snapshot.artwork ?? (isSameTrack ? previous?.artwork : nil),
            sourceBundleID: source)

        var elapsed = snapshot.elapsed ?? 0
        var timestamp = snapshot.timestamp ?? now
        // A play state can arrive before the matching position: rebase the one we already have.
        if isSameTrack, reported == (snapshot.elapsed, snapshot.timestamp) {
            let flipped = state.isPlaying != snapshot.isPlaying
            elapsed = flipped ? state.position(at: now) : state.elapsed
            timestamp = flipped ? now : state.timestamp
        }
        reported = (snapshot.elapsed, snapshot.timestamp)

        if history.first?.id == id {
            // Back to the previous one: what was before it comes first again.
            history.removeFirst()
        } else if !isSameTrack {
            let older = (previous.map { [$0] } ?? []) + history
            history = Array(older.filter { $0.id != id }.prefix(Self.historyLimit))
        }
        state = PlaybackState(
            track: track, isPlaying: snapshot.isPlaying, elapsed: elapsed, timestamp: timestamp,
            rate: snapshot.rate > 0 ? snapshot.rate : 1)
    }

    private func source(of snapshot: Snapshot) -> String? {
        // Some applications play through helper processes: the parent is the app the user knows.
        let candidates = [snapshot.parentBundleID, snapshot.bundleID].compactMap { $0 }
        guard isAllowed(candidates) else { return nil }
        return candidates.first(where: followed.contains) ?? candidates.first
    }

    private var followed: Set<String> { Set(players.map(\.bundleID)) }

    private func isAllowed(_ candidates: [String]) -> Bool {
        !candidates.contains(where: Browsers.contains) && (allowAllApps || candidates.contains(where: followed.contains))
    }

    private mutating func pause(now: Date) {
        // The next report must be taken as it comes, not rebased on this frozen position.
        reported = (nil, nil)
        guard state.isPlaying else { return }
        state.elapsed = state.position(at: now)
        state.timestamp = now
        state.isPlaying = false
    }
}
