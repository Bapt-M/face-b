import CoreGraphics
import RealityKit

/// Cardboard album sleeve standing upright. Origin at the centre of its bottom edge, cover facing +Z.
@MainActor
public final class SleeveEntity: Entity {
    public static let thickness: Float = 0.0036

    private let size: Float
    private let cover = ModelEntity()
    private var artwork: CGImage?

    /// `size` is the side of the square cover in metres (0.315 for a 12 inch album).
    public init(size: Float) {
        self.size = size
        super.init()
        name = "sleeve"
        build()
        setPlaceholder(symbol: "music.note")
    }

    public required convenience init() {
        self.init(size: 0.315)
    }

    /// `nil` shows the neutral cover.
    public func setArtwork(_ image: CGImage?) {
        guard let image else { return setPlaceholder(symbol: "music.note") }
        guard image !== artwork, let texture = TurntableTextures.artwork(image, side: 1024) else { return }
        artwork = image
        show(texture)
    }

    /// Neutral cover for an unknown track. `symbol` is an SF Symbol name, or any short text.
    public func setPlaceholder(symbol: String) {
        artwork = nil
        show(TurntableTextures.placeholder(symbol: symbol))
    }

    private func show(_ texture: TextureResource) {
        let print = TurntableMaterials.sleevePrint(texture)
        let card = TurntableMaterials.solid(TurntableMaterials.rgb(0.80, 0.77, 0.71), roughness: 0.8)
        cover.model?.materials = [card, print, card]
    }

    private func build() {
        // Modelled lying down, cover up, then stood on its bottom edge.
        let panel: Float = 0.0014
        let lying = Entity()
        lying.orientation = simd_quatf(angle: .pi / 2, axis: [1, 0, 0])
        lying.position = [0, size / 2, 0]
        addChild(lying)

        let board = TurntableMesh.resource(
            TurntableMesh.roundedBox([size, panel, size], corner: 0.0015, bevel: 0.0004, cornerSteps: 4, bevelSteps: 3)
                .map { $0.mapped(scale: SIMD2(repeating: 1 / size), offset: SIMD2(0.5, 0.5)) })
        let card = TurntableMaterials.solid(TurntableMaterials.rgb(0.80, 0.77, 0.71), roughness: 0.8)
        cover.model = ModelComponent(mesh: board, materials: [card, card, card])
        cover.position.y = (Self.thickness - panel) / 2
        let back = ModelEntity(mesh: board, materials: [card, card, card])
        back.position.y = -(Self.thickness - panel) / 2
        // Closed on three sides; the dark gap on the right is the opening.
        let inside = ModelEntity(
            mesh: TurntableMesh.resource(
                TurntableMesh.roundedBox(
                    [size - 0.004, Self.thickness - 2 * panel + 0.0002, size - 0.0008], corner: 0.001, bevel: 0.0002)),
            materials: Array(repeating: TurntableMaterials.felt, count: 3))
        let spine = ModelEntity(
            mesh: TurntableMesh.resource(
                TurntableMesh.roundedBox([0.0030, Self.thickness - 0.0002, size], corner: 0.0012, bevel: 0.0010)),
            materials: [card, card, card])
        spine.position.x = -size / 2 + 0.0015
        for part in [cover, back, inside, spine] { lying.addChild(part) }
    }
}
