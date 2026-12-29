import CoreGraphics
import FaceBCore
import Foundation
import RealityKit
import simd

/// Volume of a model in its own space, before any scale.
public struct ObjectBounds: Equatable, Sendable {
    public var low: SIMD3<Float>
    public var high: SIMD3<Float>

    public init(low: SIMD3<Float>, high: SIMD3<Float>) {
        self.low = low
        self.high = high
    }
}

/// Flat top of a piece of furniture.
public struct SupportTop: Equatable, Sendable {
    public var id: UUID
    /// Corners in order around the rectangle, as world (x, z).
    public var corners: [SIMD2<Float>]
    public var height: Float

    public init(id: UUID, corners: [SIMD2<Float>], height: Float) {
        self.id = id
        self.corners = corners
        self.height = height
    }
}

extension RoomScene {
    /// `nil` while the object is loading, or when its model cannot be loaded.
    public func bounds(of id: UUID) -> ObjectBounds? {
        objects[id]?.shape.map { ObjectBounds(low: $0.geometry.low, high: $0.geometry.high) }
    }

    /// Loads a model and measures it. Throws when the file cannot be loaded or holds no triangle.
    public static func bounds(of descriptor: AssetDescriptor) async throws -> ObjectBounds {
        let model = try await RoomModelLibrary.shared.model(at: RoomAssets.url(for: descriptor))
        let geometry = model.shape.geometry
        let size = geometry.high - geometry.low
        guard !geometry.isEmpty, size.max() > 0, size.max().isFinite else { throw RoomModelError.empty }
        return ObjectBounds(low: geometry.low, high: geometry.high)
    }

    /// Tops that can carry objects, highest first.
    public var supportTops: [SupportTop] {
        supportSurfaces().map { SupportTop(id: $0.id, corners: $0.surface.corners, height: $0.surface.height) }
    }

    /// Where a point of the room appears in a view of this size.
    public func screenPoint(of position: SIMD3<Float>, viewSize: CGSize) -> CGPoint? {
        roomCamera(aspect: Float(viewSize.width / max(viewSize.height, 1))).project(position, viewSize)
    }
}

public enum RoomModelError: Error {
    case empty
}
