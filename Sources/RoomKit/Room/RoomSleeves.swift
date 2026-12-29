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

    convenience init(sleeves count: Int) {
        self.init()
        let extra = Float(count - 1)
        let size = SIMD3<Float>(0.21 + extra * Self.step.x, 0.024, 0.058 + extra * Self.step.y)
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
