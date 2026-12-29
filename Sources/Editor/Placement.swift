import FaceBCore
import Foundation
import RoomKit
import simd

/// Where objects may stand. Metres, the same axes as `RoomScene`.
enum Placement {
    /// Smaller than the room itself, so that nothing can be lost far out of sight.
    static let halfWidth: Float = 3.5
    static let depth: Float = 3
    static let height: Float = 3
    static let scaleLimits: ClosedRange<Float> = 0.25...3

    static let clampLampID = "desk_lamp_arm_01"
    /// Height of the jaw of the clamp above the origin of the lamp.
    static let clampLampJaw: Float = 0.089

    static func clamp(_ value: Float, _ low: Float, _ high: Float) -> Float {
        low <= high ? min(high, max(low, value)) : (low + high) / 2
    }

    static func turn(_ v: SIMD2<Float>, by angle: Float) -> SIMD2<Float> {
        // Rotation about +Y, applied to (x, z).
        let c = cos(angle), s = sin(angle)
        return [c * v.x + s * v.y, -s * v.x + c * v.y]
    }

    /// Corners of the footprint, relative to the origin of the object.
    static func footprint(_ bounds: ObjectBounds, scale: Float, rotation: Float) -> [SIMD2<Float>] {
        let (low, high) = (bounds.low * scale, bounds.high * scale)
        return [(low.x, low.z), (high.x, low.z), (high.x, high.z), (low.x, high.z)].map {
            turn([$0.0, $0.1], by: rotation)
        }
    }

    /// Height of the origin above what carries the object.
    static func lift(_ assetID: String, imported: Bool, _ bounds: ObjectBounds, scale: Float) -> Float {
        if assetID == clampLampID { return -clampLampJaw * scale }
        return imported ? -bounds.low.y * scale : 0
    }

    static func onFloor(_ p: SIMD2<Float>, footprint: [SIMD2<Float>]) -> SIMD2<Float> {
        let xs = footprint.map(\.x), zs = footprint.map(\.y)
        return [
            clamp(p.x, -halfWidth - (xs.min() ?? 0), halfWidth - (xs.max() ?? 0)),
            clamp(p.y, -(zs.min() ?? 0), depth - (zs.max() ?? 0)),
        ]
    }

    static func onWall(_ p: SIMD2<Float>, _ bounds: ObjectBounds, scale: Float) -> SIMD2<Float> {
        [
            clamp(p.x, -halfWidth - bounds.low.x * scale, halfWidth - bounds.high.x * scale),
            clamp(p.y, -bounds.low.y * scale, height - bounds.high.y * scale),
        ]
    }

    /// Closest place on a top. The footprint is kept on it as far as it fits.
    static func on(_ top: SupportTop, _ p: SIMD2<Float>, footprint: [SIMD2<Float>]) -> SIMD2<Float> {
        let origin = top.corners[0]
        var result = origin
        for end in [top.corners[1], top.corners[3]] {
            let edge = end - origin
            let size = length(edge)
            guard size > 0 else { continue }
            let axis = edge / size
            let along = footprint.map { dot($0, axis) }
            let before = min(max(-(along.min() ?? 0), 0), size / 2)
            let after = min(max(along.max() ?? 0, 0), size / 2)
            result += axis * clamp(dot(p - origin, axis), before, size - after)
        }
        return result
    }

    /// An object that already overhangs, like some of the default room, may stay so but not go further.
    static func relaxed(
        _ allowed: SIMD2<Float>, wanted: SIMD2<Float>, old: SIMD2<Float>, oldAllowed: SIMD2<Float>
    ) -> SIMD2<Float> {
        let slack = old - oldAllowed
        return allowed + simd_clamp(wanted - allowed, simd_min(slack, .zero), simd_max(slack, .zero))
    }

    static func distance(_ p: SIMD2<Float>, to top: SupportTop) -> Float {
        simd_distance(p, on(top, p, footprint: []))
    }
}
