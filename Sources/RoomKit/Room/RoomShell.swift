import FaceBCore
import RealityKit
import simd

/// Wall, floor and skirting board.
@MainActor
final class RoomShell: Entity {
    static let width: Float = 16
    static let height: Float = 5
    static let depth: Float = 9

    required convenience init() { self.init(.salon) }

    init(_ decor: Decor) {
        super.init()
        name = "shell"
        let wall = ModelEntity(
            mesh: Self.plane(Self.width, Self.height, tile: 2.2),
            materials: [decor == .desk ? Self.smoothPlaster() : Self.plaster()])
        wall.orientation = simd_quatf(angle: .pi / 2, axis: [1, 0, 0])
        wall.position.y = Self.height / 2
        addChild(wall)

        let floor = ModelEntity(
            mesh: Self.plane(Self.width, Self.depth, tile: 2.4),
            materials: [Self.wood()])
        floor.position.z = Self.depth / 2
        addChild(floor)

        let paint = TurntableMaterials.solid(TurntableMaterials.rgb(0.80, 0.74, 0.64), roughness: 0.55)
        let skirting = ModelEntity(
            mesh: TurntableMesh.resource(
                TurntableMesh.roundedBox([Self.width, 0.085, 0.016], corner: 0.002, bevel: 0.004)),
            materials: [paint, paint, paint])
        skirting.position = [0, 0.0425, 0.008]
        addChild(skirting)

        // Light never reaches the corner between the wall and the floor as well as the rest.
        var shade = UnlitMaterial(color: .black)
        shade.blending = .transparent(
            opacity: .init(
                scale: 0.55,
                texture: RoomTextures.clamped(RoomTextures.gray(width: 4, height: 256) { _, v in v * v * v })))
        let foot = ModelEntity(
            mesh: TurntableMesh.resource([.plane(width: Self.width, depth: 0.9)]), materials: [shade])
        foot.orientation = wall.orientation
        foot.position = [0, 0.45, 0.0015]
        addChild(foot)
        let edge = ModelEntity(
            mesh: TurntableMesh.resource([.plane(width: Self.width, depth: 0.7)]), materials: [shade])
        edge.orientation = simd_quatf(angle: .pi, axis: [0, 1, 0])
        edge.position = [0, 0.0012, 0.366]
        addChild(edge)
    }

    private static func plane(_ width: Float, _ depth: Float, tile: Float) -> MeshResource {
        TurntableMesh.resource([.plane(width: width, depth: depth).mapped(scale: [width / tile, depth / tile])])
    }

    private static func wood() -> PhysicallyBasedMaterial {
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(
            tint: TurntableMaterials.rgb(1, 0.93, 0.85),
            texture: RoomTextures.file("floor_diffuse", .color).map { TurntableMaterials.sampled($0) })
        material.metallic = 0.0
        if let map = RoomTextures.file("floor_roughness", .raw) {
            material.roughness = .init(texture: TurntableMaterials.sampled(map))
        }
        if let map = RoomTextures.file("floor_normal", .normal) {
            material.normal = .init(texture: TurntableMaterials.sampled(map))
        }
        return material
    }

    private static func smoothPlaster() -> PhysicallyBasedMaterial {
        TurntableMaterials.solid(TurntableMaterials.rgb(0.80, 0.70, 0.57), roughness: 0.95)
    }

    private static func plaster() -> PhysicallyBasedMaterial {
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(
            tint: .white, texture: RoomTextures.plaster.map { TurntableMaterials.sampled($0) })
        material.metallic = 0.0
        material.roughness = 0.95
        if let map = RoomTextures.file("wall_normal", .normal) {
            material.normal = .init(texture: TurntableMaterials.sampled(map))
        }
        return material
    }
}
