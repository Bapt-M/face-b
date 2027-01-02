import Foundation

/// Lyrics with the time of each line.
public struct Lyrics: Sendable, Equatable {
    public struct Line: Sendable, Equatable {
        public var time: TimeInterval
        /// Empty while nobody sings.
        public var text: String

        public init(time: TimeInterval, text: String) { (self.time, self.text) = (time, text) }
    }

    public let lines: [Line]

    /// Reads the LRC format; `nil` when no line has both a time and words.
    public init?(lrc: String) {
        var lines: [Line] = []
        var offset = 0.0
        for row in lrc.split(whereSeparator: \.isNewline) {
            var rest = row.drop(while: \.isWhitespace)
            if let match = rest.prefixMatch(of: #/\[offset:\s*([+-]?\d{1,6})\s*\]/#.ignoresCase()) {
                offset = (Double(match.1) ?? 0) / 1000
                continue
            }
            var times: [TimeInterval] = []
            while let match = rest.prefixMatch(of: #/\[(\d{1,3}):(\d{1,2}(?:[.:]\d{1,3})?)\]\s*/#) {
                let seconds = Double(match.2.replacing(":", with: ".")) ?? 0
                times.append((Double(match.1) ?? 0) * 60 + seconds)
                rest = rest[match.range.upperBound...]
            }
            // Some files also give the time of each word.
            let text = rest.replacing(#/<\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?>\s*/#, with: "")
                .trimmingCharacters(in: .whitespaces)
            lines += times.map { Line(time: $0, text: text) }
        }
        guard lines.contains(where: { !$0.text.isEmpty }) else { return nil }
        // A positive offset shows the lines sooner.
        self.lines = lines.enumerated()
            .sorted { ($0.element.time, $0.offset) < ($1.element.time, $1.offset) }
            .map { Line(time: max(0, $0.element.time - offset), text: $0.element.text) }
    }

    /// The line sung at a position, `nil` before the first one.
    public func index(at position: TimeInterval) -> Int? { lines.lastIndex { $0.time <= position } }

    /// When the line changes from now on, if the playback goes on; empty when paused.
    public func changes(in state: PlaybackState, after date: Date) -> [Date] {
        guard state.isPlaying, state.rate > 0 else { return [] }
        let position = state.position(at: date)
        // Slightly late rather than just before the line.
        return lines.filter { $0.time > position }
            .map { date.addingTimeInterval(($0.time - position) / state.rate + 0.02) }
    }
}

/// Where the middle of the lyrics is, in fractions of the screen from its top left corner.
public struct LyricsPlace: Sendable, Codable, Equatable {
    /// Width of the block, in fractions of the screen.
    public static let width = 0.26
    public static let height = 0.24

    public let x: Double
    public let y: Double

    /// Keeps the block on the screen.
    public init(x: Double, y: Double) {
        func clamp(_ value: Double, _ size: Double) -> Double {
            value.isFinite ? min(1 - size / 2, max(size / 2, value)) : 0.5
        }
        self.x = clamp(x, Self.width)
        self.y = clamp(y, Self.height)
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(x: values.decode(Double.self, forKey: .x), y: values.decode(Double.self, forKey: .y))
    }

    /// A free part of the wall in the default room.
    public static func standard(_ framing: CameraFraming, in decor: Decor = .salon) -> LyricsPlace {
        if decor == .desk { return framing == .wide ? LyricsPlace(x: 0.27, y: 0.3) : LyricsPlace(x: 0.25, y: 0.19) }
        return switch framing {
        case .wide: LyricsPlace(x: 0.29, y: 0.16)
        case .mid: LyricsPlace(x: 0.87, y: 0.17)
        case .close: LyricsPlace(x: 0.54, y: 0.17)
        case .near: LyricsPlace(x: 0.27, y: 0.17)
        case .television: LyricsPlace(x: 0.26, y: 0.24)
        }
    }
}

public enum LyricsStatus: Sendable, Equatable {
    /// Off, hidden, or nothing to look for.
    case idle
    case searching
    case found(Lyrics)
    case missing
    case unreachable
}
