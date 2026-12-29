import CoreGraphics
import FaceBCore

/// What the app needs from a room on the desktop, however it is drawn.
@MainActor
public protocol DesktopRoom: AnyObject {
    var ambience: Ambience { get set }
    var framing: CameraFraming { get set }
    var isPaused: Bool { get set }
    var isLampOn: Bool { get }
    func toggleLamp()
    /// `upcoming` holds the next tracks, the first one first; empty when the player does not tell.
    func apply(state: PlaybackState, history: [Track], upcoming: [Track])
    func hotspotRect(_ hotspot: Hotspot, viewSize: CGSize) -> CGRect?
    func waitUntilLoaded() async
}
