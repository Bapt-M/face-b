import FaceBCore
import Foundation
import os

/// Asks lrclib.net, a free and open database, for the timed lyrics of the current track.
/// Only the title, the artist and the duration are sent, without any account.
@MainActor
public final class LyricsFinder {
    public private(set) var status = LyricsStatus.idle
    public var onChange: (() -> Void)?

    /// Gives `nil` when the server has no such record, and throws when it cannot be asked.
    public typealias Fetch = @Sendable (URL) async throws -> Data?

    private struct Key: Hashable {
        var title: String
        var artist: String
        var duration: Int?
    }

    private let fetch: Fetch
    /// Skipping through tracks must not send a request for each of them.
    private let delay: Duration
    private let retryDelay: Duration
    private var current: Key?
    /// `nil` values are tracks without timed lyrics.
    private var known: [Key: Lyrics?] = [:]
    private var search: Task<Void, Never>?
    private static let log = Logger(subsystem: "FaceB", category: "Lyrics")

    public convenience init() { self.init(fetch: Self.download) }

    public init(fetch: @escaping Fetch, delay: Duration = .milliseconds(700), retryDelay: Duration = .seconds(60)) {
        (self.fetch, self.delay, self.retryDelay) = (fetch, delay, retryDelay)
    }

    /// Call it whenever the player changes. `isActive` is false when nothing is on screen or the option is off.
    public func follow(_ track: Track?, isActive: Bool) {
        let key = isActive ? track.flatMap(Self.key) : nil
        guard key != current else { return }
        current = key
        search?.cancel()
        search = nil
        guard let key, let track else { return show(.idle) }
        if let found = known[key] { return show(found.map(LyricsStatus.found) ?? .missing) }
        show(.searching)
        search = Task { [weak self, fetch, delay, retryDelay] in
            try? await Task.sleep(for: delay)
            while !Task.isCancelled {
                do {
                    let found = try await Self.lyrics(of: track, fetch)
                    guard !Task.isCancelled, let self else { return }
                    if known.count >= 50 { known = [:] }
                    known[key] = .some(found)
                    return show(found.map(LyricsStatus.found) ?? .missing)
                } catch {
                    guard !Task.isCancelled else { return }
                    Self.log.notice("Lyrics unreachable: \(error.localizedDescription, privacy: .public)")
                    self?.show(.unreachable)
                    try? await Task.sleep(for: retryDelay)
                }
            }
        }
    }

    private func show(_ new: LyricsStatus) {
        guard new != status else { return }
        status = new
        onChange?()
    }

    private static func key(_ track: Track) -> Key? {
        guard !track.title.isEmpty, !track.artist.isEmpty else { return nil }
        return Key(title: track.title, artist: track.artist, duration: seconds(track))
    }

    private nonisolated static func seconds(_ track: Track) -> Int? {
        track.duration.flatMap { $0.isFinite && (1...3600).contains($0) ? Int($0.rounded()) : nil }
    }

    private struct Record: Decodable {
        var trackName: String?
        var artistName: String?
        var duration: Double?
        var syncedLyrics: String?

        var lyrics: Lyrics? { syncedLyrics.flatMap(Lyrics.init(lrc:)) }
    }

    private nonisolated static func lyrics(of track: Track, _ fetch: Fetch) async throws -> Lyrics? {
        let seconds = seconds(track)
        if let seconds {
            let url = url("get", [
                "track_name": track.title, "artist_name": track.artist, "duration": String(seconds),
            ])
            if let data = try await fetch(url), let lyrics = try JSONDecoder().decode(Record.self, from: data).lyrics {
                return lyrics
            }
        }
        // Players often add "(feat. …)" or "- Remastered" to the title, and other artists to the first one.
        let url = url("search", ["track_name": mainTitle(track.title), "artist_name": mainArtist(track.artist)])
        guard let data = try await fetch(url) else { return nil }
        let records = try JSONDecoder().decode([Record].self, from: data).filter {
            UpcomingTracks.isSame(track, Track(
                id: "", title: $0.trackName ?? "", artist: $0.artistName ?? "", album: "", sourceBundleID: ""))
        }
        guard let seconds else { return records.lazy.compactMap(\.lyrics).first }
        // Another version of the song would not be in time.
        func gap(_ record: Record) -> Double { abs((record.duration ?? .infinity) - Double(seconds)) }
        return records.filter { gap($0) <= 3 }.sorted { gap($0) < gap($1) }.lazy.compactMap(\.lyrics).first
    }

    nonisolated static func mainTitle(_ title: String) -> String {
        let start = title.prefix { !"([".contains($0) }
        let main = (start.range(of: " - ").map { start[..<$0.lowerBound] } ?? start).trimmingCharacters(in: .whitespaces)
        return main.isEmpty ? title : main
    }

    nonisolated static func mainArtist(_ artist: String) -> String {
        let ends = [",", ";", " feat", " ft.", " & "].compactMap {
            artist.range(of: $0, options: .caseInsensitive)?.lowerBound
        }
        let main = artist[..<(ends.min() ?? artist.endIndex)].trimmingCharacters(in: .whitespaces)
        return main.isEmpty ? artist : main
    }

    private nonisolated static func url(_ method: String, _ query: [String: String]) -> URL {
        // URLComponents leaves "+" as it is, which servers read as a space.
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        let text = query.sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&")
        return URL(string: "https://lrclib.net/api/\(method)?\(text)")!
    }

    private nonisolated static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 20
        configuration.httpAdditionalHeaders = ["User-Agent": "FaceB"]
        return URLSession(configuration: configuration)
    }()

    private nonisolated static func download(_ url: URL) async throws -> Data? {
        let (data, response) = try await session.data(from: url)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200 where data.count < 4 << 20: return data
        case 404: return nil
        default: throw URLError(.badServerResponse)
        }
    }
}
