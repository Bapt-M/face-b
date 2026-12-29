import Foundation
import RealityKit
import simd

/// Small procedural modeller: surfaces of revolution, bevelled boxes and swept tubes.
struct TurntableMesh {
    private var positions: [SIMD3<Float>] = []
    private var normals: [SIMD3<Float>] = []
    private var tangents: [SIMD3<Float>] = []
    private var uvs: [SIMD2<Float>] = []
    private var indices: [UInt32] = []

    @MainActor
    static func resource(_ parts: [TurntableMesh]) -> MeshResource {
        let descriptors = parts.enumerated().map { index, part in
            var descriptor = MeshDescriptor(name: "part\(index)")
            descriptor.positions = MeshBuffer(part.positions)
            descriptor.normals = MeshBuffer(part.normals)
            descriptor.tangents = MeshBuffer(part.tangents)
            descriptor.bitangents = MeshBuffer(zip(part.normals, part.tangents).map { cross($0, $1) })
            descriptor.textureCoordinates = MeshBuffer(part.uvs)
            descriptor.primitives = .triangles(part.indices)
            descriptor.materials = .allFaces(UInt32(index))
            return descriptor
        }
        do {
            return try MeshResource.generate(from: descriptors)
        } catch {
            preconditionFailure("Invalid procedural mesh: \(error)")
        }
    }

    private mutating func add(
        _ position: SIMD3<Float>, _ normal: SIMD3<Float>, _ tangent: SIMD3<Float>, _ uv: SIMD2<Float>
    ) {
        positions.append(position)
        normals.append(normal)
        tangents.append(tangent)
        uvs.append(uv)
    }

    /// Emits a quad between two rings of `stride` vertices, wound to face the vertex normals.
    private mutating func quad(_ a: UInt32, _ b: UInt32, _ c: UInt32, _ d: UInt32) {
        triangle(a, b, c)
        triangle(a, c, d)
    }

    private mutating func triangle(_ a: UInt32, _ b: UInt32, _ c: UInt32) {
        let (pa, pb, pc) = (positions[Int(a)], positions[Int(b)], positions[Int(c)])
        let face = cross(pb - pa, pc - pa)
        guard length_squared(face) > 1e-20 else { return }
        let facing = dot(face, normals[Int(a)] + normals[Int(b)] + normals[Int(c)])
        indices += facing >= 0 ? [a, b, c] : [a, c, b]
    }

    func mapped(scale: SIMD2<Float>, offset: SIMD2<Float> = .zero) -> TurntableMesh {
        var copy = self
        copy.uvs = uvs.map { $0 * scale + offset }
        return copy
    }

    // MARK: Profiles

    /// Corner of a profile, rounded by `fillet`.
    struct Corner {
        var x: Float
        var y: Float
        var fillet: Float

        init(_ x: Float, _ y: Float, _ fillet: Float = 0) {
            self.x = x
            self.y = y
            self.fillet = fillet
        }
    }

    private struct ProfilePoint {
        var position: SIMD2<Float>
        var normal: SIMD2<Float>
        var distance: Float = 0
    }

    /// Turns a polyline into points with smooth fillets. Travelling along +x, normals point to +y.
    private static func profile(_ corners: [Corner], arcSteps: Int) -> [ProfilePoint] {
        var points: [ProfilePoint] = []
        func normal(_ d: SIMD2<Float>) -> SIMD2<Float> { SIMD2(-d.y, d.x) }
        for i in corners.indices {
            let p = SIMD2(corners[i].x, corners[i].y)
            let previous = i > 0 ? normalize(p - SIMD2(corners[i - 1].x, corners[i - 1].y)) : nil
            let next = i + 1 < corners.count ? normalize(SIMD2(corners[i + 1].x, corners[i + 1].y) - p) : nil
            guard let before = previous, let after = next else {
                points.append(ProfilePoint(position: p, normal: normal((previous ?? next)!)))
                continue
            }
            let turn = acos(min(1, max(-1, dot(before, after))))
            let fillet = corners[i].fillet
            guard fillet > 0, turn > 0.01 else {
                points.append(ProfilePoint(position: p, normal: normal(before)))
                points.append(ProfilePoint(position: p, normal: normal(after)))
                continue
            }
            let side: Float = before.x * after.y - before.y * after.x > 0 ? 1 : -1
            let begin = p - before * (fillet * tan(turn / 2))
            let center = begin + normal(before) * (side * fillet)
            for step in 0...arcSteps {
                let angle = side * turn * Float(step) / Float(arcSteps)
                let n = normal(before)
                let rotated = SIMD2(n.x * cos(angle) - n.y * sin(angle), n.x * sin(angle) + n.y * cos(angle))
                points.append(ProfilePoint(position: center - rotated * (side * fillet), normal: rotated))
            }
        }
        for i in points.indices.dropFirst() {
            points[i].distance = points[i - 1].distance + distance(points[i].position, points[i - 1].position)
        }
        return points
    }

    // MARK: Shapes

    /// Surface of revolution around Y. `corners` go from the top centre outwards, then down.
    /// Tangents follow the circumference, which gives turned metal and vinyl their anisotropy.
    static func lathe(
        _ corners: [Corner], segments: Int = 64, arcSteps: Int = 4,
        uv: (_ angle: Float, _ radius: Float, _ distance: Float) -> SIMD2<Float> = { a, _, s in
            SIMD2(a / (2 * .pi), s * 12)
        }
    ) -> TurntableMesh {
        var mesh = TurntableMesh()
        let points = profile(corners, arcSteps: arcSteps)
        for point in points {
            for i in 0...segments {
                let angle = 2 * Float.pi * Float(i) / Float(segments)
                let (c, s) = (cos(angle), sin(angle))
                mesh.add(
                    SIMD3(point.position.x * c, point.position.y, -point.position.x * s),
                    normalize(SIMD3(point.normal.x * c, point.normal.y, -point.normal.x * s)),
                    SIMD3(-s, 0, -c),
                    uv(angle, point.position.x, point.distance))
            }
        }
        let stride = UInt32(segments + 1)
        for ring in 0..<UInt32(points.count - 1) {
            for i in 0..<UInt32(segments) {
                let a = ring * stride + i
                mesh.quad(a, a + 1, a + stride + 1, a + stride)
            }
        }
        return mesh
    }

    /// Box with rounded vertical corners and bevelled horizontal edges, centred on the origin.
    /// Returns the sides, the top and the bottom. UVs are in metres and run on from the top to the front.
    /// `tile` stretches the sides slightly so that a texture of that length closes without a seam.
    static func roundedBox(
        _ size: SIMD3<Float>, corner: Float, bevel: Float, cornerSteps: Int = 10, bevelSteps: Int = 5,
        tile: Float? = nil
    ) -> [TurntableMesh] {
        let half = size / 2
        // The outline starts and ends at the front centre so that the front UVs match the top.
        var outline: [(point: SIMD2<Float>, normal: SIMD2<Float>)] = [(SIMD2(0, half.z), SIMD2(0, 1))]
        let centers = [
            SIMD2(half.x - corner, half.z - corner), SIMD2(half.x - corner, corner - half.z),
            SIMD2(corner - half.x, corner - half.z), SIMD2(corner - half.x, half.z - corner),
        ]
        for (index, center) in centers.enumerated() {
            for step in 0...cornerSteps {
                let angle = Float.pi / 2 * (1 - Float(index) - Float(step) / Float(cornerSteps))
                let normal = SIMD2(cos(angle), sin(angle))
                outline.append((center + normal * corner, normal))
            }
        }
        outline.append(outline[0])

        let perimeter = zip(outline, outline.dropFirst()).reduce(0) { $0 + distance($1.0.point, $1.1.point) }
        let stretch = tile.map { max(1, (perimeter / $0).rounded()) * $0 / perimeter } ?? 1

        let rim = profile(
            [Corner(-bevel * 2, half.y), Corner(0, half.y, bevel), Corner(0, -half.y, bevel), Corner(-bevel * 2, -half.y)],
            arcSteps: bevelSteps
        ).dropFirst().dropLast()

        var sides = TurntableMesh()
        for point in rim {
            var run: Float = 0
            for (i, edge) in outline.enumerated() {
                if i > 0 { run += distance(edge.point, outline[i - 1].point) }
                let plan = edge.point + edge.normal * point.position.x
                sides.add(
                    SIMD3(plan.x, point.position.y, plan.y),
                    normalize(SIMD3(edge.normal.x * point.normal.x, point.normal.y, edge.normal.y * point.normal.x)),
                    SIMD3(edge.normal.y, 0, -edge.normal.x),
                    SIMD2(run * stretch, -half.z - point.distance))
            }
        }
        let stride = UInt32(outline.count)
        for ring in 0..<UInt32(rim.count - 1) {
            for i in 0..<(stride - 1) {
                let a = ring * stride + i
                sides.quad(a, a + 1, a + stride + 1, a + stride)
            }
        }

        func cap(_ y: Float, _ up: Float) -> TurntableMesh {
            var cap = TurntableMesh()
            cap.add(SIMD3(0, y, 0), SIMD3(0, up, 0), SIMD3(1, 0, 0), .zero)
            for edge in outline {
                let plan = edge.point - edge.normal * bevel
                cap.add(SIMD3(plan.x, y, plan.y), SIMD3(0, up, 0), SIMD3(1, 0, 0), SIMD2(plan.x, -plan.y))
            }
            for i in 1..<UInt32(outline.count) { cap.triangle(0, i, i + 1) }
            return cap
        }
        return [sides, cap(half.y, 1), cap(-half.y, -1)]
    }

    /// Round tube along a smooth path, with domed ends.
    static func tube(_ path: [SIMD3<Float>], radius: Float, segments: Int = 24) -> TurntableMesh {
        var mesh = TurntableMesh()
        var direction = normalize(path[1] - path[0])
        var side = normalize(cross(abs(direction.y) < 0.9 ? SIMD3(0, 1, 0) : SIMD3(1, 0, 0), direction))
        var rings = 0
        var run: Float = 0

        func ring(_ center: SIMD3<Float>, _ scale: Float, _ along: Float, into mesh: inout TurntableMesh) {
            let up = cross(direction, side)
            for i in 0...segments {
                let angle = 2 * Float.pi * Float(i) / Float(segments)
                let radial = side * cos(angle) + up * sin(angle)
                mesh.add(
                    center + radial * (radius * scale), normalize(radial * scale + direction * along), direction,
                    SIMD2(run, Float(i) / Float(segments)))
            }
        }

        let domeSteps = 4
        for step in 0..<domeSteps {
            let angle = Float.pi / 2 * Float(step) / Float(domeSteps)
            ring(path[0] - direction * (radius * cos(angle)), sin(angle), -cos(angle), into: &mesh)
            rings += 1
        }
        for i in path.indices {
            let next = i + 1 < path.count ? path[i + 1] - path[i] : path[i] - path[i - 1]
            let previous = i > 0 ? path[i] - path[i - 1] : next
            direction = normalize(normalize(next) + normalize(previous))
            side = normalize(side - direction * dot(side, direction))
            if i > 0 { run += length(previous) }
            ring(path[i], 1, 0, into: &mesh)
            rings += 1
        }
        for step in 1...domeSteps {
            let angle = Float.pi / 2 * Float(step) / Float(domeSteps)
            ring(path[path.count - 1] + direction * (radius * sin(angle)), cos(angle), sin(angle), into: &mesh)
            rings += 1
        }

        let stride = UInt32(segments + 1)
        for ring in 0..<UInt32(rings - 1) {
            for i in 0..<UInt32(segments) {
                let a = ring * stride + i
                mesh.quad(a, a + 1, a + stride + 1, a + stride)
            }
        }
        return mesh
    }

    /// Horizontal rectangle facing up, UVs from 0 to 1 with v growing towards the back.
    static func plane(width: Float, depth: Float) -> TurntableMesh {
        var mesh = TurntableMesh()
        for (x, z) in [(-1, 1), (1, 1), (1, -1), (-1, -1)] as [(Float, Float)] {
            mesh.add(
                SIMD3(x * width / 2, 0, z * depth / 2), SIMD3(0, 1, 0), SIMD3(1, 0, 0),
                SIMD2((x + 1) / 2, (1 - z) / 2))
        }
        mesh.quad(0, 1, 2, 3)
        return mesh
    }

    /// Cubic Bézier samples, without the first point.
    static func bezier(
        _ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>, steps: Int
    ) -> [SIMD3<Float>] {
        (1...steps).map { step in
            let t = Float(step) / Float(steps)
            let u = 1 - t
            let start: SIMD3<Float> = a * (u * u * u) + b * (3 * u * u * t)
            let end: SIMD3<Float> = c * (3 * u * t * t) + d * (t * t * t)
            return start + end
        }
    }
}
