import CoreGraphics
import FaceBCore
import Foundation
import ImageIO
import RealityKit

/// Album sleeves leaning in the slots of a walnut block.
@MainActor
final class SleeveStand: Entity {
    private(set) var sleeves: [SleeveEntity] = []
    private static let lean: Float = 9 * .pi / 180
    private static let step = SIMD2<Float>(0.040, 0.015)

    /// A `wide` block is as long as the sleeve.
    convenience init(sleeves count: Int, wide: Bool = false) {
        self.init()
        let extra = Float(count - 1)
        let size = SIMD3<Float>((wide ? 0.345 : 0.21) + extra * Self.step.x, 0.024, 0.058 + extra * Self.step.y)
        let block = ModelEntity(
            mesh: TurntableMesh.resource(
                TurntableMesh.roundedBox(size, corner: 0.004, bevel: 0.002)
                    .map { $0.mapped(scale: SIMD2(1 / 0.5, 1 / 0.45)) }),
            materials: Array(repeating: TurntableMaterials.walnut, count: 3))
        block.position.y = size.y / 2
        addChild(block)
        RoomMerge.merge(self)
        for i in 0..<count {
            let sleeve = SleeveEntity(size: 0.315)
            RoomMerge.merge(sleeve)
            let offset = Float(i) - extra / 2
            sleeve.position = [offset * Self.step.x, 0.011, 0.012 - offset * Self.step.y]
            sleeve.orientation = simd_quatf(angle: -Self.lean, axis: [1, 0, 0])
            addChild(sleeve)
            sleeves.append(sleeve)
        }
    }

    required init() { super.init() }
}

/// Album sleeves lying on top of each other, the next one on top.
@MainActor
final class SleevePile: Entity {
    /// From top to bottom.
    private(set) var sleeves: [SleeveEntity] = []
    /// x, z and turn in degrees; `bake.py` uses the same values.
    private static let places: [SIMD3<Float>] = [[0, 0, -7], [-0.028, -0.012, 4], [0.030, -0.020, -15], [-0.012, 0.022, 11]]

    required init() {
        super.init()
        let size: Float = 0.315, thickness = SleeveEntity.thickness
        for (i, place) in Self.places.enumerated() {
            let sleeve = SleeveEntity(size: size)
            RoomMerge.merge(sleeve)
            sleeve.orientation = simd_quatf(angle: -.pi / 2, axis: [1, 0, 0])
            sleeve.position.z = size / 2
            let holder = Entity()
            holder.position = [place.x, (Float(Self.places.count - 1 - i) + 0.5) * thickness, place.y]
            holder.orientation = simd_quatf(angle: place.z * .pi / 180, axis: [0, 1, 0])
            holder.addChild(sleeve)
            addChild(holder)
            sleeves.append(sleeve)
        }
    }
}

/// A sleeve slot remembers its cover, so that nothing is decoded or uploaded twice.
@MainActor
final class CoverSlot {
    enum Content: Hashable {
        case blank
        case symbol(String)
        case cover(Data)
    }

    private(set) var content: Content?
    private var load: Task<Void, Never>?

    func show(_ content: Content, longestSide: Int, _ present: @escaping @MainActor (Content, CGImage?) -> Void) {
        guard content != self.content else { return }
        self.content = content
        load?.cancel()
        load = nil
        guard case .cover(let data) = content else { return present(content, nil) }
        load = Task {
            let image = await CoverSlot.decode(data, longestSide)
            guard !Task.isCancelled else { return }
            present(content, image)
        }
    }

    /// To call when the sleeve itself was replaced.
    func reset() {
        load?.cancel()
        load = nil
        content = nil
    }

    func finish() async { await load?.value }

    private nonisolated static func decode(_ data: Data, _ longestSide: Int) async -> CGImage? {
        RoomTextures.decode(CGImageSourceCreateWithData(data as CFData, nil), longestSide: longestSide)
    }
}
