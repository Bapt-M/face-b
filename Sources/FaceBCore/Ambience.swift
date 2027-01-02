import Foundation

public enum Ambience: String, Sendable, Codable, CaseIterable {
    case day
    case night
}

public enum AmbienceMode: String, Sendable, Codable, CaseIterable {
    case auto
    case day
    case night

    public func resolved(at date: Date, calendar: Calendar) -> Ambience {
        switch self {
        case .day: .day
        case .night: .night
        case .auto: (8..<19).contains(calendar.component(.hour, from: date)) ? .day : .night
        }
    }
}

public enum CameraFraming: String, Sendable, Codable, CaseIterable, CodingKeyRepresentable {
    case wide
    case mid
    case close
    /// Looking down on the turntable, from right in front of it.
    case near
    /// From a sofa in front of the furniture, whose front edge is on the bottom of the screen.
    case television
}

/// A furnished room. Each one keeps its own arrangement and its own view.
public enum Decor: String, Sendable, Codable, CaseIterable, CodingKeyRepresentable {
    /// A sideboard in a living room.
    case salon
    /// A walnut desk against a wall, in warm light.
    case desk

    public var defaultFraming: CameraFraming {
        switch self {
        case .salon: .wide
        case .desk: .near
        }
    }

    /// Until the user chooses.
    public var lampFollowsCover: Bool { self == .desk }
}
