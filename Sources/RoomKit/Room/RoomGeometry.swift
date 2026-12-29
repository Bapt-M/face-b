import CoreGraphics
import FaceBCore
import RealityKit
import simd

struct Ray {
    var origin: SIMD3<Float>
    var direction: SIMD3<Float>

    func transformed(by matrix: float4x4) -> Ray {
        let o = matrix * SIMD4(origin, 1), d = matrix * SIMD4(direction, 0)
        return Ray(origin: SIMD3(o.x, o.y, o.z), direction: SIMD3(d.x, d.y, d.z))
    }

    func point(at t: Float) -> SIMD3<Float> { origin + direction * t }
}

/// Triangles of a model, in the space of its root entity.
struct ModelGeometry {
    private(set) var positions: [SIMD3<Float>] = []
    private(set) var indices: [UInt32] = []
    private(set) var low = SIMD3<Float>(repeating: .infinity)
    private(set) var high = SIMD3<Float>(repeating: -.infinity)

    var isEmpty: Bool { indices.isEmpty }

    @MainActor
    init(_ root: Entity, excluding excluded: Entity? = nil) {
        func visit(_ entity: Entity) {
            guard entity.isEnabled, entity !== excluded else { return }
            if let model = entity.components[ModelComponent.self] {
                let matrix = entity.transformMatrix(relativeTo: root)
                let contents = model.mesh.contents
                let instances = contents.instances.map { ($0.model, $0.transform) }
                for (id, transform) in instances {
                    guard let source = contents.models[id] else { continue }
                    for part in source.parts { append(part, matrix * transform) }
                }
            }
            entity.children.forEach(visit)
        }
        visit(root)
    }

    @MainActor
    private mutating func append(_ part: MeshResource.Part, _ matrix: float4x4) {
        guard let triangles = part.triangleIndices else { return }
        let base = UInt32(positions.count)
        for p in part.positions {
            let q = matrix * SIMD4(p, 1)
            let position = SIMD3(q.x, q.y, q.z)
            positions.append(position)
            low = simd_min(low, position)
            high = simd_max(high, position)
        }
        indices.reserveCapacity(indices.count + triangles.count)
        for i in triangles { indices.append(base + i) }
    }

    var corners: [SIMD3<Float>] {
        guard !isEmpty else { return [] }
        return (0..<8).map { i in
            SIMD3(i & 1 == 0 ? low.x : high.x, i & 2 == 0 ? low.y : high.y, i & 4 == 0 ? low.z : high.z)
        }
    }

    /// Distance along the ray to the closest triangle.
    func hit(_ ray: Ray) -> Float? {
        guard hitsBounds(ray) else { return nil }
        var best: Float?
        for i in stride(from: 0, to: indices.count - 2, by: 3) {
            let a = positions[Int(indices[i])]
            let e1 = positions[Int(indices[i + 1])] - a, e2 = positions[Int(indices[i + 2])] - a
            let p = cross(ray.direction, e2)
            let det = dot(e1, p)
            guard abs(det) > 1e-12 else { continue }
            let s = ray.origin - a
            let u = dot(s, p) / det
            guard u >= 0, u <= 1 else { continue }
            let q = cross(s, e1)
            let v = dot(ray.direction, q) / det
            guard v >= 0, u + v <= 1 else { continue }
            let t = dot(e2, q) / det
            if t > 0, t < best ?? .infinity { best = t }
        }
        return best
    }

    private func hitsBounds(_ ray: Ray) -> Bool {
        guard !isEmpty else { return false }
        let a = (low - ray.origin) / ray.direction, b = (high - ray.origin) / ray.direction
        let near = simd_min(a, b).max(), far = simd_max(a, b).min()
        return far >= max(near, 0)
    }

    /// True when other objects can stand on it: most of its footprint is a flat top.
    var hasFlatTop: Bool {
        guard !isEmpty else { return false }
        var area: Float = 0
        for i in stride(from: 0, to: indices.count - 2, by: 3) {
            let a = positions[Int(indices[i])], b = positions[Int(indices[i + 1])], c = positions[Int(indices[i + 2])]
            guard min(a.y, b.y, c.y) > high.y - 0.012 else { continue }
            area += abs(cross(b - a, c - a).y) / 2
        }
        let size = high - low
        return area > 0.6 * size.x * size.z
    }

    /// Outward shell used to outline the model. Vertices at the same place move together, so it has no gaps.
    @MainActor
    func shell(thickness: Float) -> MeshResource? {
        var normals: [SIMD3<Float>: SIMD3<Float>] = [:]
        func key(_ p: SIMD3<Float>) -> SIMD3<Float> { (p * 5000).rounded(.toNearestOrEven) }
        for i in stride(from: 0, to: indices.count - 2, by: 3) {
            let a = positions[Int(indices[i])], b = positions[Int(indices[i + 1])], c = positions[Int(indices[i + 2])]
            let n = cross(b - a, c - a)
            for p in [a, b, c] { normals[key(p), default: .zero] += n }
        }
        var descriptor = MeshDescriptor(name: "outline")
        descriptor.positions = MeshBuffer(positions.map { p in
            let n = normals[key(p)] ?? .zero
            let l = length(n)
            return l > 0 ? p + n / l * thickness : p
        })
        descriptor.primitives = .triangles(indices)
        return try? MeshResource.generate(from: [descriptor])
    }
}

/// Horizontal rectangle that can carry objects.
struct SupportSurface {
    /// Corners in order around the rectangle, as world (x, z).
    var corners: [SIMD2<Float>]
    var height: Float

    func contains(_ p: SIMD2<Float>, margin: Float = 0) -> Bool {
        let centre = corners.reduce(.zero, +) / Float(corners.count)
        return corners.indices.allSatisfy { i in
            let a = corners[i], edge = corners[(i + 1) % corners.count] - a
            let normal = simd_normalize(SIMD2(edge.y, -edge.x))
            let side = dot(centre - a, normal) < 0 ? -normal : normal
            return dot(p - a, side) >= -margin
        }
    }

    /// Sutherland-Hodgman clipping of a convex polygon.
    func clip(_ polygon: [SIMD2<Float>]) -> [SIMD2<Float>] {
        let centre = corners.reduce(.zero, +) / Float(corners.count)
        var result = polygon
        for i in corners.indices {
            let a = corners[i], edge = corners[(i + 1) % corners.count] - a
            var normal = SIMD2(edge.y, -edge.x)
            if dot(centre - a, normal) < 0 { normal = -normal }
            let input = result
            result = []
            for j in input.indices {
                let p = input[j], q = input[(j + 1) % input.count]
                let dp = dot(p - a, normal), dq = dot(q - a, normal)
                if dp >= 0 { result.append(p) }
                if (dp >= 0) != (dq >= 0) { result.append(p + (q - p) * (dp / (dp - dq))) }
            }
        }
        return result
    }
}
