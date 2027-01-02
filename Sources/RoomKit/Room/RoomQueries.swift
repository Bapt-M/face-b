import CoreGraphics
import FaceBCore
import Foundation
import RealityKit

/// Conversions between the view and the room. View points and rectangles have a top left origin, like SwiftUI.
/// They follow the final camera, even while the framing is still moving.
extension RoomScene {
    public struct ViewRay: Equatable, Sendable {
        public var origin: SIMD3<Float>
        /// Unit vector.
        public var direction: SIMD3<Float>
    }

    /// The camera in use for a view of this size. Start from it when the user takes control.
    public func cameraPose(viewSize: CGSize) -> CameraPose {
        let camera = camera(viewSize)
        let focus = position(at: CGPoint(x: viewSize.width / 2, y: viewSize.height / 2), viewSize: viewSize, on: .wall)
        let distance = focus.map { length($0 - camera.position) } ?? 3
        return CameraPose(
            position: camera.position, target: camera.position + camera.forward * min(distance, 8),
            fieldOfView: camera.fieldOfView)
    }

    /// Moves the camera at once; cheap enough to call on every mouse event. `nil` goes back to `framing`.
    /// Same as setting `layout.customCamera`.
    public func setCamera(_ pose: CameraPose?) {
        var changed = layout
        changed.customCamera = pose
        layout = changed
    }

    public func ray(at point: CGPoint, viewSize: CGSize) -> ViewRay {
        let ray = camera(viewSize).ray(at: point, viewSize)
        return ViewRay(origin: ray.origin, direction: ray.direction)
    }

    /// Where a view point falls on the floor, on the wall, or on top of a piece of furniture.
    ///
    /// `nil` when it falls elsewhere. Pass the dragged object as `excluding`, so that it does not support itself.
    public func position(
        at point: CGPoint, viewSize: CGSize, on support: Support, excluding: UUID? = nil
    ) -> SIMD3<Float>? {
        let ray = camera(viewSize).ray(at: point, viewSize)
        func hit(_ axis: Int, _ value: Float) -> SIMD3<Float>? {
            let t = (value - ray.origin[axis]) / ray.direction[axis]
            guard t.isFinite, t > 0 else { return nil }
            var result = ray.point(at: t)
            result[axis] = value
            return result
        }
        let half = RoomShell.width / 2
        switch support {
        case .floor:
            return hit(1, 0).flatMap { abs($0.x) <= half && (0...RoomShell.depth).contains($0.z) ? $0 : nil }
        case .wall:
            return hit(2, 0).flatMap { abs($0.x) <= half && (0...RoomShell.height).contains($0.y) ? $0 : nil }
        case .furniture:
            let hits = supportSurfaces().compactMap { id, surface -> SIMD3<Float>? in
                guard id != excluding, let p = hit(1, surface.height), surface.contains([p.x, p.z]) else { return nil }
                return p
            }
            return hits.min { distance($0, ray.origin) < distance($1, ray.origin) }
        }
    }

    /// The closest object under a view point.
    public func object(at point: CGPoint, viewSize: CGSize) -> UUID? {
        let ray = camera(viewSize).ray(at: point, viewSize)
        var best: (id: UUID, distance: Float)?
        for (id, object) in objects {
            guard let shape = object.shape else { continue }
            // The parameter of the ray is the same in both spaces: its direction is not normalised again.
            let local = ray.transformed(by: object.node.transformMatrix(relativeTo: root).inverse)
            if let t = shape.geometry.hit(local), t < best?.distance ?? .infinity { best = (id, t) }
        }
        return best?.id
    }

    /// Visible part of an object, or `nil` when it is out of view.
    public func rect(of id: UUID, viewSize: CGSize) -> CGRect? {
        guard let object = objects[id], let shape = object.shape else { return nil }
        return rect(around: shape.outline, of: object.node, viewSize)
    }

    private func rect(around points: [SIMD3<Float>], of node: Entity, _ viewSize: CGSize) -> CGRect? {
        guard viewSize.width > 0, viewSize.height > 0 else { return nil }
        let camera = camera(viewSize), matrix = node.transformMatrix(relativeTo: root)
        var box = CGRect.null
        for p in points {
            let q = matrix * SIMD4(p, 1)
            guard let point = camera.project(SIMD3(q.x, q.y, q.z), viewSize) else { continue }
            box = box.union(CGRect(origin: point, size: .zero))
        }
        let visible = box.intersection(CGRect(origin: .zero, size: viewSize))
        return visible.isNull || visible.width < 1 || visible.height < 1 ? nil : visible
    }

    /// Clickable area, or `nil` when the object is missing or out of view.
    public func hotspotRect(_ hotspot: Hotspot, viewSize: CGSize) -> CGRect? {
        if hotspot == .next, let top = objects.values.lazy.compactMap({ $0.content as? SleevePile }).first?.sleeves.first {
            let box = top.visualBounds(relativeTo: top)
            let corners = [(box.min.x, box.min.y), (box.max.x, box.min.y), (box.min.x, box.max.y), (box.max.x, box.max.y)]
            return rect(around: corners.map { [$0.0, $0.1, box.max.z] }, of: top, viewSize)
        }
        let match = layout.objects.first { placed in
            guard let object = objects[placed.id], object.shape != nil else { return false }
            return switch hotspot {
            case .previous: placed.assetID == RoomAssets.previousSleeveID
            case .next: placed.assetID == RoomAssets.nextSleeveID
            case .turntable: placed.assetID == RoomAssets.turntableID
            case .lamp: object.lamp != nil
            case .current: placed.assetID == RoomAssets.currentSleeveID
            case .stack: placed.assetID == RoomAssets.recentStackID || placed.assetID == RoomAssets.pileID
            }
        }
        return match.flatMap { rect(of: $0.id, viewSize: viewSize) }
    }

    private func camera(_ size: CGSize) -> RoomCamera {
        roomCamera(aspect: Float(size.width / max(size.height, 1)))
    }
}
