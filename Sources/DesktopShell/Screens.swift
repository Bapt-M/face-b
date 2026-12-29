import AppKit
import ColorSync

public struct DisplayInfo: Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    /// Global AppKit coordinates (bottom left origin).
    public var frame: CGRect
    /// The Mac's own screen.
    public var isBuiltIn: Bool

    public init(id: String, name: String, frame: CGRect, isBuiltIn: Bool = false) {
        self.id = id
        self.name = name
        self.frame = frame
        self.isBuiltIn = isBuiltIn
    }

    @MainActor
    public static func connected() -> [DisplayInfo] {
        NSScreen.screens.map {
            DisplayInfo(
                id: stableID(of: $0), name: $0.localizedName, frame: $0.frame,
                isBuiltIn: CGDisplayIsBuiltin(number(of: $0)) != 0)
        }
    }

    /// The display UUID, which survives reboots and reconnections.
    @MainActor
    public static func stableID(of screen: NSScreen) -> String {
        let number = number(of: screen)
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue(),
              let string = CFUUIDCreateString(nil, uuid)
        else { return "display-\(number)" }
        return string as String
    }

    @MainActor
    private static func number(of screen: NSScreen) -> CGDirectDisplayID {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        return (screen.deviceDescription[key] as? NSNumber)?.uint32Value ?? 0
    }
}

public enum ScreenSelection {
    /// `nil` selects every screen, an empty list none.
    /// The Mac's own screen stands in while none of the chosen screens is connected.
    public static func selected(from connected: [DisplayInfo], enabled: [String]?) -> [DisplayInfo] {
        guard let enabled else { return connected }
        guard !enabled.isEmpty else { return [] }
        let chosen = connected.filter { enabled.contains($0.id) }
        return chosen.isEmpty ? connected.filter(\.isBuiltIn) : chosen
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
