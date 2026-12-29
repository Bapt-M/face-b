import Foundation
import RealityKit

/// A loaded model, shared by every room that shows it.
@MainActor
final class RoomModel {
    let template: Entity
    private(set) lazy var shape = RoomShape(ModelGeometry(template))

    init(_ template: Entity) { self.template = template }
}

/// What the room needs to know about the volume of an object, in its own space.
@MainActor
final class RoomShape {
    let geometry: ModelGeometry
    /// Few points with nearly the same silhouette as the whole model.
    let outline: [SIMD3<Float>]
    /// Rectangle (x, z) touching the support.
    let base: (low: SIMD2<Float>, high: SIMD2<Float>)?
    let hasFlatTop: Bool

    init(_ geometry: ModelGeometry) {
        self.geometry = geometry
        hasFlatTop = geometry.hasFlatTop
        outline = Self.extremes(of: geometry.positions)
        var low = SIMD2<Float>(repeating: .infinity), high = -low
        for p in geometry.positions where p.y < geometry.low.y + 0.02 {
            low = simd_min(low, [p.x, p.z])
            high = simd_max(high, [p.x, p.z])
        }
        base = low.x < high.x ? (low, high) : nil
    }

    private static func extremes(of points: [SIMD3<Float>]) -> [SIMD3<Float>] {
        guard !points.isEmpty else { return [] }
        let count = 96
        let directions = (0..<count).map { i -> SIMD3<Float> in
            let y = 1 - 2 * (Float(i) + 0.5) / Float(count), angle = Float(i) * 2.39996
            let r = (1 - y * y).squareRoot()
            return [cos(angle) * r, y, sin(angle) * r]
        }
        var best = [(Float, SIMD3<Float>)](repeating: (-.infinity, .zero), count: count)
        for p in points {
            for i in 0..<count {
                let d = dot(p, directions[i])
                if d > best[i].0 { best[i] = (d, p) }
            }
        }
        return Array(Set(best.map(\.1)))
    }
}

/// Loads each file once, however many rooms use it, and forgets it when no room does.
@MainActor
final class RoomModelLibrary {
    static let shared = RoomModelLibrary()

    private struct WeakModel { weak var value: RoomModel? }
    private var models: [URL: WeakModel] = [:]
    private var loads: [URL: Task<RoomModel, any Error>] = [:]

    func model(at url: URL) async throws -> RoomModel {
        if let model = models[url]?.value { return model }
        if let load = loads[url] { return try await load.value }
        let load = Task { RoomModel(try await Entity(contentsOf: url)) }
        loads[url] = load
        defer { loads[url] = nil }
        let model = try await load.value
        models[url] = WeakModel(value: model)
        return model
    }
}
