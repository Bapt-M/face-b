import AppKit
import ColorSync

public struct DisplayInfo: Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    /// Global AppKit coordinates (bottom left origin).
    public var frame: CGRect

    public init(id: String, name: String, frame: CGRect) {
        self.id = id
        self.name = name
        self.frame = frame
    }

    @MainActor
    public static func connected() -> [DisplayInfo] {
        NSScreen.screens.map { DisplayInfo(id: stableID(of: $0), name: $0.localizedName, frame: $0.frame) }
    }

    /// The display UUID, which survives reboots and reconnections.
    @MainActor
    public static func stableID(of screen: NSScreen) -> String {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        let number = (screen.deviceDescription[key] as? NSNumber)?.uint32Value ?? 0
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue(),
              let string = CFUUIDCreateString(nil, uuid)
        else { return "display-\(number)" }
        return string as String
    }
}

public enum ScreenSelection {
    /// `nil` selects every screen, an empty list none. Disconnected identifiers are ignored.
    public static func selected(from connected: [DisplayInfo], enabled: [String]?) -> [DisplayInfo] {
        guard let enabled else { return connected }
        return connected.filter { enabled.contains($0.id) }
    }

    /// The new value of `enabledDisplayIDs` after switching one screen on or off.
    /// Choices made for disconnected screens are kept.
    public static func setting(
        _ id: String, enabled isOn: Bool, in enabled: [String]?, connected: [DisplayInfo]
    ) -> [String]? {
        let connectedIDs = connected.map(\.id)
        var result = enabled ?? connectedIDs
        result.removeAll { $0 == id }
        if isOn { result.append(id) }
        return Set(result) == Set(connectedIDs) ? nil : result
    }
}

public enum ScreenCoordinates {
    /// Converts a top left origin view rectangle to global AppKit coordinates.
    public static func globalRect(for viewRect: CGRect, in screenFrame: CGRect) -> CGRect {
        CGRect(
            x: screenFrame.minX + viewRect.minX,
            y: screenFrame.maxY - viewRect.maxY,
            width: viewRect.width,
            height: viewRect.height)
    }

    public static func viewRect(for globalRect: CGRect, in screenFrame: CGRect) -> CGRect {
        CGRect(
            x: globalRect.minX - screenFrame.minX,
            y: screenFrame.maxY - globalRect.maxY,
            width: globalRect.width,
            height: globalRect.height)
    }
}
