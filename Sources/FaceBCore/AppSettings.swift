import Foundation

/// The players the app can follow. Only the first one is followed until the user says otherwise.
public enum MusicPlayer: String, Sendable, Codable, CaseIterable {
    case deezer
    case spotify
    case appleMusic

    public var bundleID: String {
        switch self {
        case .deezer: "com.deezer.deezer-desktop"
        case .spotify: "com.spotify.client"
        case .appleMusic: "com.apple.Music"
        }
    }

    public var name: String {
        switch self {
        case .deezer: "Deezer"
        case .spotify: "Spotify"
        case .appleMusic: "Apple Music"
        }
    }
}

/// Where the realistic images of the current room stand.
public enum RealisticStatus: Sendable, Equatable {
    case ready
    /// The room was rearranged and can be computed again.
    case available
    case needsBlender
    /// From 0 to 1.
    case computing(Double)
    case failed(String)
}

public struct AppSettings: Sendable, Codable, Equatable {
    public var ambience: AmbienceMode
    public var framing: CameraFraming
    public var transparentBackground: Bool
    /// Images computed beforehand instead of live 3D.
    public var isRealistic: Bool
    public var clickZonesEnabled: Bool
    public var allowAllApps: Bool
    /// `nil` means every display.
    public var enabledDisplayIDs: [String]?
    public var launchAtLogin: Bool
    public var players: Set<MusicPlayer>
    /// Reads the queue that Deezer keeps on this Mac and asks Deezer for the covers.
    public var showsUpcoming: Bool
    /// Off by default: the current title is then sent to an outside service.
    public var showsLyrics: Bool
    /// Where the user moved the lyrics; each framing leaves another part of the wall free.
    public var lyricsPlaces: [CameraFraming: LyricsPlace]

    public init(
        ambience: AmbienceMode = .auto,
        framing: CameraFraming = .wide,
        transparentBackground: Bool = false,
        isRealistic: Bool = true,
        clickZonesEnabled: Bool = true,
        allowAllApps: Bool = false,
        enabledDisplayIDs: [String]? = nil,
        launchAtLogin: Bool = false,
        players: Set<MusicPlayer> = [.deezer],
        showsUpcoming: Bool = true,
        showsLyrics: Bool = false,
        lyricsPlaces: [CameraFraming: LyricsPlace] = [:]
    ) {
        self.ambience = ambience
        self.framing = framing
        self.transparentBackground = transparentBackground
        self.isRealistic = isRealistic
        self.clickZonesEnabled = clickZonesEnabled
        self.allowAllApps = allowAllApps
        self.enabledDisplayIDs = enabledDisplayIDs
        self.launchAtLogin = launchAtLogin
        self.players = players
        self.showsUpcoming = showsUpcoming
        self.showsLyrics = showsLyrics
        self.lyricsPlaces = lyricsPlaces
    }

    /// The place of the lyrics in the current framing.
    public var lyricsPlace: LyricsPlace {
        get { lyricsPlaces[framing] ?? .standard(framing) }
        set { lyricsPlaces[framing] = newValue }
    }

    // Missing keys fall back to defaults so that older files stay readable.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        ambience = try values.decodeIfPresent(AmbienceMode.self, forKey: .ambience) ?? ambience
        framing = try values.decodeIfPresent(CameraFraming.self, forKey: .framing) ?? framing
        transparentBackground = try values.decodeIfPresent(Bool.self, forKey: .transparentBackground) ?? transparentBackground
        isRealistic = try values.decodeIfPresent(Bool.self, forKey: .isRealistic) ?? isRealistic
        showsUpcoming = try values.decodeIfPresent(Bool.self, forKey: .showsUpcoming) ?? showsUpcoming
        showsLyrics = try values.decodeIfPresent(Bool.self, forKey: .showsLyrics) ?? showsLyrics
        lyricsPlaces = try values.decodeIfPresent([CameraFraming: LyricsPlace].self, forKey: .lyricsPlaces) ?? lyricsPlaces
        clickZonesEnabled = try values.decodeIfPresent(Bool.self, forKey: .clickZonesEnabled) ?? clickZonesEnabled
        allowAllApps = try values.decodeIfPresent(Bool.self, forKey: .allowAllApps) ?? allowAllApps
        enabledDisplayIDs = try values.decodeIfPresent([String].self, forKey: .enabledDisplayIDs)
        launchAtLogin = try values.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? launchAtLogin
        players = try values.decodeIfPresent(Set<MusicPlayer>.self, forKey: .players) ?? players
    }
}
