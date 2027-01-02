import CoreGraphics
import FaceBCore
import Foundation

/// Images of a room computed beforehand by `Resources/bake/bake.py`, one set per framing and per light.
///
/// Every value is linear light. For each light there is the room with black covers and pictures (`base`), what white ones add
/// (`gain`), what the arm changes at each of its positions (`delta`), and what a white record label adds (`label`).
public struct RealisticPack: Sendable {
    enum Light: String, CaseIterable, Sendable {
        case day, night, lamp
    }

    struct Quad: Decodable, Sendable {
        /// `frame3` is the picture of the object 3 of the layout.
        var name: String
        /// Width / height, 1 for the covers.
        var aspect: CGFloat?
        /// Row-major homography from image pixels to cover coordinates, origin at the top left of the cover.
        var h: [Float]
        var corners: [[CGFloat]]
    }

    struct View: Decodable, Sendable {
        /// x0, y0, x1, y1 in image pixels, origin at the top left.
        var crop: [Int]
        var labelRect: [Int]
        var label: [Float]
        /// Closest first.
        var quads: [Quad]
        var turntable: [CGFloat]
        var lamp: [CGFloat]?
    }

    private struct Info: Decodable {
        var width: Int
        var height: Int
        var lowered: Int
        var raised: Int
        var views: [String: View]
    }

    /// Proportions of the images are close to those of the screen: only a strip is cut off.
    private static let aspects: ClosedRange<CGFloat> = 1.3...2.0

    /// Name of the only view of a room with its own camera: every framing shows it.
    static let customView = "custom"

    public let directory: URL
    let size: CGSize
    let lowered: Int
    let raised: Int
    /// A framing is missing when the images were computed before it existed.
    let views: [CameraFraming: View]
    private let hasCustomView: Bool

    public init?(directory: URL) {
        guard
            let data = try? Data(contentsOf: directory.appendingPathComponent("scene.json")),
            let info = try? JSONDecoder().decode(Info.self, from: data),
            info.width > 0, info.height > 0, info.lowered > 1, info.raised > 1
        else { return nil }
        self.directory = directory
        size = CGSize(width: info.width, height: info.height)
        (lowered, raised) = (info.lowered, info.raised)
        var views: [CameraFraming: View] = [:]
        hasCustomView = info.views[Self.customView] != nil
        for framing in CameraFraming.allCases {
            guard
                let view = info.views[Self.customView] ?? info.views[framing.rawValue], view.crop.count == 4, view.labelRect.count == 4,
                view.label.count == 9, view.quads.allSatisfy({ $0.h.count == 9 }), view.turntable.count == 4
            else { continue }
            views[framing] = view
        }
        guard !views.isEmpty else { return nil }
        self.views = views
    }

    /// The images of the default rooms. Some framings are left out, to keep the app small.
    public static let bundled = RealisticPack(
        directory: RoomKitResources.directory.appendingPathComponent("realistic"))
    static let bundledDesk = RealisticPack(
        directory: RoomKitResources.directory.appendingPathComponent("realistic-desk"))

    public static func bundled(for decor: Decor) -> RealisticPack? {
        switch decor {
        case .salon: bundled
        case .desk: bundledDesk
        }
    }

    public static func fits(_ size: CGSize) -> Bool {
        size.height > 0 && aspects.contains(size.width / size.height)
    }

    /// The bundled images show one arrangement only. The pictures of the frames are free.
    @MainActor
    public static func matches(_ layout: RoomLayout) -> Bool {
        let layout = RoomScene.resolved(layout)
        let objects = layout.objects.map { object in
            var object = object
            object.photoPath = nil
            return object
        }
        return objects == RoomScene.defaultLayout(layout.decor).objects && layout.customCamera == nil
    }

    public func shows(_ framing: CameraFraming) -> Bool { views[framing] != nil }

    public func hasSameImages(as other: RealisticPack?) -> Bool {
        directory == other?.directory && Set(views.keys) == other.map { Set($0.views.keys) }
    }

    static func pictureName(_ index: Int) -> String { "frame\(index)" }

    func url(_ framing: CameraFraming, _ light: Light, _ kind: String) -> URL {
        let view = hasCustomView ? Self.customView : framing.rawValue
        let file = directory.appendingPathComponent("\(view)-\(light.rawValue)\(kind)")
        let compact = file.appendingPathExtension("heic")
        // `bake.py` writes linear EXR; `pack.swift` shrinks the large ones.
        return FileManager.default.fileExists(atPath: compact.path) ? compact : file.appendingPathExtension("exr")
    }

    /// Scale and offset that fill a view with the image, centred. The bottom is never cut where the furniture touches it.
    func placement(in view: CGSize, _ framing: CameraFraming) -> (scale: CGFloat, origin: CGPoint) {
        let isAtBottom = framing == .television && !hasCustomView
        let scale = max(view.width / size.width, view.height / size.height)
        return (scale, CGPoint(
            x: (view.width - size.width * scale) / 2, y: (view.height - size.height * scale) * (isAtBottom ? 1 : 0.5)))
    }
}
