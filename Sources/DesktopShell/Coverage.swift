import CoreGraphics
import Foundation

/// The occlusion state of a desktop window is not enough: the menu bar and the Dock are translucent, so a
/// window that fills the rest of the screen leaves it "visible" for the window server.
enum Coverage {
    /// Whether the union of `windows` hides all of `area`. Slivers thinner than `tolerance` are ignored.
    static func isCovered(_ area: CGRect, by windows: [CGRect], tolerance: CGFloat = 2) -> Bool {
        var remaining = [area]
        for window in windows {
            remaining = remaining.flatMap { subtract(window, from: $0) }
                .filter { $0.width > tolerance && $0.height > tolerance }
            if remaining.isEmpty { return true }
        }
        return remaining.isEmpty
    }

    private static func subtract(_ hole: CGRect, from rect: CGRect) -> [CGRect] {
        let cut = rect.intersection(hole)
        guard !cut.isNull, !cut.isEmpty else { return [rect] }
        return [
            CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: cut.minY - rect.minY),
            CGRect(x: rect.minX, y: cut.maxY, width: rect.width, height: rect.maxY - cut.maxY),
            CGRect(x: rect.minX, y: cut.minY, width: cut.minX - rect.minX, height: cut.height),
            CGRect(x: cut.maxX, y: cut.minY, width: rect.maxX - cut.maxX, height: cut.height),
        ].filter { !$0.isEmpty }
    }

    /// Bounds of the opaque application windows on screen, in Core Graphics coordinates (top left origin).
    /// Reading bounds needs no screen recording permission.
    static func applicationWindows() -> [CGRect] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { window in
            guard window[kCGWindowLayer as String] as? Int == 0,
                window[kCGWindowAlpha as String] as? Double ?? 1 > 0.95,
                let bounds = window[kCGWindowBounds as String] as? NSDictionary
            else { return nil }
            return CGRect(dictionaryRepresentation: bounds)
        }
    }
}
