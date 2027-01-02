import FaceBCore

public struct MenuState: Equatable, Sendable {
    public static let maximumLineLength = 40

    public var title: String
    public var artist: String?
    public var playPauseTitle: String
    public var transportEnabled: Bool
    public var statusLine: String?

    public init(playback: PlaybackState, statusLine: String? = nil, canControl: Bool = true) {
        if let track = playback.track {
            title = Self.truncated(track.title.isEmpty ? "Titre inconnu" : track.title)
            artist = track.artist.isEmpty ? nil : Self.truncated(track.artist)
            transportEnabled = canControl
        } else {
            title = "Aucun morceau en cours"
            artist = nil
            transportEnabled = false
        }
        playPauseTitle = playback.track == nil ? "Lecture/Pause" : playback.isPlaying ? "Pause" : "Lecture"
        self.statusLine = statusLine?.isEmpty == false ? statusLine : nil
    }

    public static func truncated(_ text: String, to length: Int = maximumLineLength) -> String {
        let line = String(text.map { $0.isNewline ? " " : $0 })
        guard line.count > length else { return line }
        var head = line.prefix(max(0, length - 1))
        while head.last == " " { head = head.dropLast() }
        return head + "…"
    }
}

extension AmbienceMode {
    var label: String {
        switch self {
        case .auto: "Auto"
        case .day: "Jour"
        case .night: "Nuit"
        }
    }
}

extension CameraFraming {
    var label: String {
        switch self {
        case .wide: "Large"
        case .mid: "Moyen"
        case .close: "Proche"
        case .near: "Au plus près"
        case .television: "Télévision"
        }
    }
}

extension Decor {
    public var label: String {
        switch self {
        case .salon: "Salon"
        case .desk: "Bureau"
        }
    }
}
