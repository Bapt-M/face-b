import AppKit
import RealityKit
import simd

/// Joins the parts of an entity that share a material: every part costs CPU time in every image.
@MainActor
enum RoomMerge {
    /// `movable` entities move on their own and are merged separately. `kept` ones change their material later.
    static func merge(_ root: Entity, movable: [Entity] = [], kept: Set<String> = []) {
        for node in [root] + movable {
            var groups: [Look: [(entity: Entity, material: PhysicallyBasedMaterial)]] = [:]
            func visit(_ entity: Entity) {
                guard entity.isEnabled, entity === node || !movable.contains(where: { $0 === entity }) else { return }
                if let model = entity.components[ModelComponent.self], !kept.contains(entity.name) {
                    let materials = model.materials.compactMap { $0 as? PhysicallyBasedMaterial }
                    let looks = Set(materials.map(Look.init))
                    if materials.count == model.materials.count, looks.count == 1, let look = looks.first {
                        groups[look, default: []].append((entity, materials[0]))
                    }
                }
                entity.children.forEach(visit)
            }
            visit(node)
            for group in groups.values { join(group.map(\.entity), group[0].material, in: node) }
        }
    }

    private static func join(_ entities: [Entity], _ material: PhysicallyBasedMaterial, in node: Entity) {
        var positions: [SIMD3<Float>] = [], normals: [SIMD3<Float>] = [], coordinates: [SIMD2<Float>] = []
        var tangents: [SIMD3<Float>] = [], bitangents: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        var parts = 0
        for entity in entities {
            guard let contents = entity.components[ModelComponent.self]?.mesh.contents else { return }
            let placement = entity.transformMatrix(relativeTo: node)
            for instance in contents.instances {
                guard let model = contents.models[instance.model] else { return }
                let matrix = placement * instance.transform
                let turn = float3x3(matrix.columns.0.xyz, matrix.columns.1.xyz, matrix.columns.2.xyz)
                for part in model.parts {
                    guard let partNormals = part.normals, let partCoordinates = part.textureCoordinates,
                        let triangles = part.triangleIndices
                    else { return }
                    let base = UInt32(positions.count)
                    positions += part.positions.map { (matrix * SIMD4($0, 1)).xyz }
                    normals += partNormals.map { normalize(turn * $0) }
                    coordinates += partCoordinates.elements
                    tangents += (part.tangents?.elements ?? []).map { turn * $0 }
                    bitangents += (part.bitangents?.elements ?? []).map { turn * $0 }
                    indices += triangles.map { base + $0 }
                    parts += 1
                }
            }
        }
        guard parts > 1, normals.count == positions.count, coordinates.count == positions.count else { return }
        var descriptor = MeshDescriptor(name: "merged")
        descriptor.positions = MeshBuffer(positions)
        descriptor.normals = MeshBuffer(normals)
        descriptor.textureCoordinates = MeshBuffer(coordinates)
        if tangents.count == positions.count, bitangents.count == positions.count {
            descriptor.tangents = MeshBuffer(tangents)
            descriptor.bitangents = MeshBuffer(bitangents)
        }
        descriptor.primitives = .triangles(indices)
        guard let mesh = try? MeshResource.generate(from: [descriptor]) else { return }
        for entity in entities { entity.components.remove(ModelComponent.self) }
        node.addChild(ModelEntity(mesh: mesh, materials: [material]))
    }

    /// What tells two materials apart in the turntable and the sleeves.
    private struct Look: Hashable {
        private let tint: NSColor
        private let textures: [ObjectIdentifier?]
        private let values: [Float]

        init(_ m: PhysicallyBasedMaterial) {
            tint = m.baseColor.tint
            textures = [m.baseColor.texture, m.roughness.texture, m.normal.texture, m.metallic.texture]
                .map { $0.map { ObjectIdentifier($0.resource) } }
            values = [
                m.metallic.scale, m.roughness.scale, m.specular.scale, m.anisotropyLevel.scale, m.clearcoat.scale,
                m.emissiveIntensity,
            ]
        }
    }
}

private extension SIMD4<Float> {
    var xyz: SIMD3<Float> { SIMD3(x, y, z) }
}
