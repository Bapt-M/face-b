import FaceBCore
import Foundation
import os

/// Identifiers and files behind the objects of a room.
///
/// Some objects are built by the app instead of being loaded from the catalog. They appear in `RoomLayout`
/// like any other object, with one of the `reservedIDs` as `assetID`.
public enum RoomAssets {
    public static let turntableID = "faceb.turntable"
    public static let currentSleeveID = "faceb.sleeve.current"
    public static let previousSleeveID = "faceb.sleeve.previous"
    public static let nextSleeveID = "faceb.sleeve.next"
    public static let recentStackID = "faceb.sleeves.recent"
    /// The next track on top of the following ones, lying on the desk.
    public static let pileID = "faceb.sleeves.pile"
    public static let cabinetID = "modern_wooden_cabinet"
    public static let deskID = "walnut_desk"

    /// Not in the catalog: never offer them in a list of objects to add.
    public static let reservedIDs: Set<String> = [
        turntableID, currentSleeveID, previousSleeveID, nextSleeveID, recentStackID, pileID,
    ]

    /// An editor may move these objects but must not delete or duplicate them.
    public static func protectedIDs(in decor: Decor) -> Set<String> {
        switch decor {
        case .salon: reservedIDs.subtracting([pileID]).union([cabinetID])
        case .desk: [turntableID, currentSleeveID, pileID, deskID]
        }
    }

    public static func bundledCatalog() -> [AssetDescriptor] {
        let url = RoomKitResources.directory.appendingPathComponent("catalog.json")
        do {
            return try JSONDecoder().decode([AssetDescriptor].self, from: Data(contentsOf: url))
        } catch {
            log.error("Cannot read the catalog: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    /// `file` is a name inside the bundled resources, or an absolute path for imported models.
    public static func url(for descriptor: AssetDescriptor) -> URL {
        descriptor.file.hasPrefix("/")
            ? URL(fileURLWithPath: descriptor.file)
            : RoomKitResources.directory.appendingPathComponent(descriptor.file)
    }

    /// Final scale of an object: 1 means the normal size of its asset.
    public static func effectiveScale(of object: PlacedObject, _ descriptor: AssetDescriptor?) -> Float {
        let scale = object.scale * (descriptor?.defaultScale ?? 1)
        return scale.isFinite && scale > 0 ? scale : 1
    }

    static let log = Logger(subsystem: "FaceB", category: "Room")
}

extension RoomScene {
    /// The furnished room shown until the user changes it.
    ///
    /// `LayoutStore.load()` returns a layout without objects when nothing has been saved. `RoomScene` shows such a
    /// layout literally, as an empty room, so callers must replace it first with `RoomScene.resolved(_:)`.
    public static func defaultLayout(_ decor: Decor = .salon) -> RoomLayout {
        switch decor {
        case .salon: salon
        case .desk: desk
        }
    }

    /// `scripts/realistic/desk.json` holds the same objects in the same order.
    private static var desk: RoomLayout {
        let top: Float = 0.74
        return RoomLayout(decor: .desk, objects: [
            object(21, RoomAssets.deskID, [0, 0, 0], .floor),
            object(22, RoomAssets.turntableID, [0.01, top, 0.36], .furniture),
            object(23, RoomAssets.currentSleeveID, [-0.42, top, 0.45], turn: 8, .furniture),
            object(24, RoomAssets.pileID, [0.445, top, 0.44], .furniture),
            object(25, "glass_lamp", [0.545, top, 0.19], .furniture),
            // Out of the closest view, where it only lights the cover.
            object(26, "glass_lamp", [-0.90, top, 0.15], turn: 130, .furniture),
            object(27, "backlit_frame", [0.17, 1.05, 0], .wall),
        ])
    }

    private static var salon: RoomLayout {
        // The lamp is a clamp: its jaw is 0.089 m above its origin and grips the left edge of the cabinet.
        let top: Float = 0.68, edge: Float = -1.2206
        return RoomLayout(objects: [
            object(1, RoomAssets.cabinetID, [0, 0, 0.31], .floor),
            object(2, RoomAssets.turntableID, [-0.53, top, 0.31], .furniture),
            object(3, RoomAssets.previousSleeveID, [-0.96, top, 0.25], turn: 10, .furniture),
            object(4, RoomAssets.currentSleeveID, [-0.10, top, 0.24], turn: -5, .furniture),
            object(5, RoomAssets.nextSleeveID, [0.25, top, 0.24], turn: -8, .furniture),
            object(6, RoomAssets.recentStackID, [0.69, top, 0.30], turn: 6, .furniture),
            object(7, "desk_lamp_arm_01", [edge + 0.008, top - 0.089, 0.20], .furniture),
            object(8, "marble_bust_01", [1.09, top, 0.26], turn: -24, .furniture),
            object(9, "hanging_picture_frame_01", [0.36, 1.55, 0], .wall),
            object(10, "potted_plant_01", [-1.86, 0, 0.48], turn: 40, .floor),
            object(11, "mid_century_lounge_chair", [1.93, 0, 0.72], turn: -34, .floor),
        ])
    }

    /// The layout to show for a stored one: a layout without objects means "use the default room".
    /// The photo and the camera are kept.
    public static func resolved(_ layout: RoomLayout) -> RoomLayout {
        guard layout.objects.isEmpty else { return layout }
        var result = layout
        result.objects = defaultLayout(layout.decor).objects
        result.sharePhoto()
        return result
    }

    // Fixed identifiers, so that every screen and every launch agree on them.
    private static func object(
        _ index: UInt8, _ assetID: String, _ position: SIMD3<Float>, turn degrees: Float = 0, _ support: Support
    ) -> PlacedObject {
        PlacedObject(
            id: UUID(uuid: (0xFA, 0xCE, 0xB0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, index)),
            assetID: assetID, position: position, rotationY: degrees * .pi / 180, support: support)
    }
}
