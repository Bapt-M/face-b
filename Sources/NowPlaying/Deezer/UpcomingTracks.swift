import FaceBCore
import Foundation
import os

/// The tracks around the current one in Deezer, with their covers: the order comes from this Mac, titles and covers from the public
/// Deezer catalogue. Only track numbers are sent, without any account.
@MainActor
public final class UpcomingTracks {
    /// The next one first. Empty when unknown. A track that could not be read keeps its place, without a cover.
    public private(set) var tracks: [Track] = []
    /// The one before the current track in the queue, which is not always the last one played.
    public private(set) var previous: Track?
    /// Whether the queue is known: without a previous track, the current one is then the first.
    public private(set) var isKnown = false
    /// A large cover of the current track.
    public private(set) var currentCover: Data?
    public var onChange: (() -> Void)?

    public static let count = 7
    /// How many are kept before the current track, to go back without waiting.
    private static let countBefore = 2

    typealias Fetch = @Sendable (URL) async -> Data?

    private let readQueue: @Sendable () -> DeezerQueue?
    private let stamp: @Sendable () -> Date?
    private let fetch: Fetch
    private var current: Track?
    private var isEnabled = true
    private var known: [String: Track] = [:]
    private var refresh: Task<Void, Never>?
    private var timer: Timer?
    private var lastStamp: Date?
    /// When to ask again for what could not be read.
    private var retry: Date?
    /// The part of the queue that was read, and where the current track is in it, `nil` when it is not there.
    private var window: [Track] = []
    private var index: Int?
    private static let log = Logger(subsystem: "FaceB", category: "Deezer")

    public convenience init() {
        self.init(readQueue: { DeezerQueue.read() }, stamp: { DeezerQueue.stamp() }, fetch: Self.download)
    }

    init(readQueue: @escaping @Sendable () -> DeezerQueue?, stamp: @escaping @Sendable () -> Date?, fetch: @escaping Fetch) {
        (self.readQueue, self.stamp, self.fetch) = (readQueue, stamp, fetch)
    }

    /// Call it whenever the player changes. `isActive` is false when nothing is on screen or the option is off.
    public func follow(_ track: Track?, isActive: Bool) {
        let track = track?.sourceBundleID == MusicPlayer.deezer.bundleID ? track : nil
        let isActive = isActive && track != nil
        let wasActive = timer != nil
        if isActive != wasActive {
            timer?.invalidate()
            // Deezer saves its queue up to a minute after it changed.
            timer = isActive ? Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.poll() }
            } : nil
        }
        let isSame = Self.key(track) == Self.key(current)
        current = track
        guard !isSame || (isActive && !wasActive) else { return }
        if track == nil {
            show([], at: nil)
        } else if !isSame, let track {
            // Probably a neighbour: no need to wait for the file.
            let from = index ?? 0
            index = window.indices.filter { Self.isSame(window[$0], track) }
                .min { abs($0 - from - 1) < abs($1 - from - 1) }
            // Otherwise the covers stay until the queue has been read again.
            if let index { show(window, at: index) } else { currentCover = nil }
        }
        if isActive { update() }
    }

    private func poll() {
        guard stamp() != lastStamp || retry.map({ $0 <= Date() }) == true else { return }
        update()
    }

    private func update() {
        (lastStamp, retry) = (stamp(), nil)
        refresh?.cancel()
        let (readQueue, current) = (readQueue, current)
        refresh = Task { [weak self] in
            let queue = await Task.detached(priority: .utility) { readQueue() }.value
            guard !Task.isCancelled, let self, let current else { return }
            let position = if let queue { await locate(current, in: queue) } else { Int?.none }
            guard !Task.isCancelled else { return }
            guard let queue, let position else {
                // The file may be late, but covers of another queue must not stay.
                if index == nil || queue == nil { show([], at: nil) }
                retry = Date(timeIntervalSinceNow: 10)
                return
            }
            let first = max(0, position - Self.countBefore)
            let ids = queue.trackIDs[first..<min(position + 1 + Self.count, queue.trackIDs.count)]
            let found = await load(Array(ids))
            guard !Task.isCancelled else { return }
            // Every track keeps its place, or the next cover would be the one after it.
            let window = ids.map {
                found[$0] ?? Track(id: $0, title: "", artist: "", album: "", sourceBundleID: MusicPlayer.deezer.bundleID)
            }
            show(window, at: position - first)
            if zip(ids, window).contains(where: { !$0.isEmpty && $1.artwork == nil }) {
                retry = Date(timeIntervalSinceNow: 30)
            }
            if known.count > 60 { known = found }
        }
    }

    /// Where the current track is, starting from the saved position, which may be late by a track or two.
    private func locate(_ track: Track, in queue: DeezerQueue) async -> Int? {
        // Deezer only saves about once a minute: after several skips, what was read before knows better.
        if let index, !window[index].title.isEmpty {
            let places = queue.trackIDs.indices.filter { queue.trackIDs[$0] == window[index].id }
            if let place = places.min(by: { abs($0 - queue.position) < abs($1 - queue.position) }) { return place }
        }
        for step in [0, 1, -1, 2, 3] {
            let index = queue.position + step
            guard queue.trackIDs.indices.contains(index), !queue.trackIDs[index].isEmpty else { continue }
            let id = queue.trackIDs[index]
            if let found = await load([id])[id], Self.isSame(found, track) { return index }
            if Task.isCancelled { return nil }
        }
        return nil
    }

    private func load(_ ids: [String]) async -> [String: Track] {
        let missing = Set(ids).filter { !$0.isEmpty && known[$0]?.artwork == nil }
        let fetch = fetch
        await withTaskGroup(of: Track?.self) { group in
            for id in missing { group.addTask { await Self.track(id, fetch) } }
            for await track in group { if let track { known[track.id] = track } }
        }
        return ids.reduce(into: [:]) { $0[$1] = known[$1] }
    }

    private struct Answer: Decodable {
        struct Artist: Decodable { var name: String }
        struct Album: Decodable {
            var title: String
            var cover_xl: String?
        }
        var title: String
        var duration: Double?
        var artist: Artist
        var album: Album
    }

    private nonisolated static func track(_ id: String, _ fetch: Fetch) async -> Track? {
        guard let url = URL(string: "https://api.deezer.com/track/\(id)"), let data = await fetch(url),
            let answer = try? JSONDecoder().decode(Answer.self, from: data)
        else { return nil }
        var artwork: Data?
        // Covers are only taken from Deezer's own servers.
        if let cover = answer.album.cover_xl.flatMap(URL.init(string:)), cover.scheme == "https",
            let host = cover.host(), host.hasSuffix(".dzcdn.net") || host.hasSuffix(".deezer.com") {
            artwork = await fetch(cover)
        }
        return Track(
            id: id, title: answer.title, artist: answer.artist.name, album: answer.album.title,
            duration: answer.duration, artwork: artwork, sourceBundleID: MusicPlayer.deezer.bundleID)
    }

    private nonisolated static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 15
        configuration.httpAdditionalHeaders = ["User-Agent": "FaceB"]
        configuration.urlCache = URLCache(memoryCapacity: 4 << 20, diskCapacity: 60 << 20)
        return URLSession(configuration: configuration)
    }()

    private nonisolated static func download(_ url: URL) async -> Data? {
        guard let (data, response) = try? await session.data(from: url),
            (response as? HTTPURLResponse)?.statusCode == 200, data.count < 8 << 20
        else { return nil }
        return data
    }

    private func show(_ window: [Track], at index: Int?) {
        let before = (tracks, previous, currentCover, isKnown)
        (self.window, self.index) = (window, index)
        isKnown = index != nil
        tracks = index.map { Array(window[($0 + 1)...]) } ?? []
        previous = index.flatMap { $0 > 0 ? window[$0 - 1] : nil }
        currentCover = index.flatMap { window[$0].artwork }
        if before != (tracks, previous, currentCover, isKnown) { onChange?() }
    }

    private static func key(_ track: Track?) -> [String]? { track.map { [$0.title, $0.artist, $0.album] } }

    /// The catalogue often names another version: only the start of the title and the main artist are compared.
    nonisolated static func isSame(_ a: Track, _ b: Track) -> Bool {
        func words(_ text: String) -> [Substring] {
            text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
                .split { !$0.isLetter && !$0.isNumber }
        }
        func title(_ text: String) -> [Substring] {
            let start = words(String(text.prefix { !"([-".contains($0) }))
            return start.isEmpty ? words(text) : start
        }
        let (first, second) = (words(a.artist), words(b.artist))
        guard !first.isEmpty, !second.isEmpty else { return false }
        return title(a.title) == title(b.title) && (first.starts(with: second) || second.starts(with: first)
            || !Set(first).isDisjoint(with: second) && a.title == b.title)
    }
}
