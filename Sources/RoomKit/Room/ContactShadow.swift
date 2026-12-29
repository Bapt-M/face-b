import CoreGraphics
import RealityKit
import simd

/// Baked soft darkening where an object touches its support.
@MainActor
enum ContactShadow {
    /// Same look for the same key, so an unchanged shadow is not built again.
    struct Shape: Equatable {
        var low: SIMD2<Float>
        var high: SIMD2<Float>
        var softness: Float
        /// The support, in the space of the object. `nil` when it has no edge nearby.
        var surface: [SIMD2<Float>]?
    }

    static func material(strength: Float) -> UnlitMaterial {
        var material = UnlitMaterial(color: .black)
        material.blending = .transparent(opacity: .init(scale: strength, texture: .init(texture)))
        return material
    }

    /// Nine tiles, so that the blur keeps its width whatever the size of the object.
    static func mesh(_ shape: Shape) -> MeshResource? {
        let s = shape.softness
        let inner = simd_min((shape.high - shape.low) / 2, SIMD2(repeating: s))
        let xs = [shape.low.x - s, shape.low.x + inner.x, shape.high.x - inner.x, shape.high.x + s]
        let zs = [shape.low.y - s, shape.low.y + inner.y, shape.high.y - inner.y, shape.high.y + s]
        let us: [Float] = [0, 0.5, 0.5, 1]
        let surface = shape.surface.map { SupportSurface(corners: $0, height: 0) }
        var positions: [SIMD3<Float>] = [], uvs: [SIMD2<Float>] = [], indices: [UInt32] = []
        for i in 0..<3 {
            for j in 0..<3 where xs[i + 1] > xs[i] && zs[j + 1] > zs[j] {
                var polygon = [
                    SIMD2(xs[i], zs[j]), SIMD2(xs[i], zs[j + 1]), SIMD2(xs[i + 1], zs[j + 1]), SIMD2(xs[i + 1], zs[j]),
                ]
                if let surface { polygon = surface.clip(polygon) }
                guard polygon.count >= 3 else { continue }
                let first = UInt32(positions.count)
                for p in polygon {
                    let u = us[i] + (us[i + 1] - us[i]) * (p.x - xs[i]) / (xs[i + 1] - xs[i])
                    let v = us[j] + (us[j + 1] - us[j]) * (p.y - zs[j]) / (zs[j + 1] - zs[j])
                    positions.append([p.x, 0, p.y])
                    uvs.append([u, v])
                }
                for k in 1..<UInt32(polygon.count - 1) { indices += [first, first + k, first + k + 1] }
            }
        }
        guard !indices.isEmpty else { return nil }
        var descriptor = MeshDescriptor(name: "contact")
        descriptor.positions = MeshBuffer(positions)
        descriptor.normals = MeshBuffer(positions.map { _ in SIMD3<Float>(0, 1, 0) })
        descriptor.textureCoordinates = MeshBuffer(uvs)
        descriptor.primitives = .triangles(indices)
        return try? MeshResource.generate(from: [descriptor])
    }

    private static let texture = RoomTextures.gray(width: 128, height: 128) { u, v in
        func edge(_ x: Float) -> Float {
            let t = 1 - abs(2 * x - 1)
            return t * t * (3 - 2 * t)
        }
        return edge(u) * edge(v)
    }
}
