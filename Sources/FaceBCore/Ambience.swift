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

public enum CameraFraming: String, Sendable, Codable, CaseIterable {
    case wide
    case mid
    case close
    /// From the front, 45 degrees down on the top of the furniture.
    case television
}
