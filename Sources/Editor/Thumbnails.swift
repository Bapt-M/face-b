import CoreGraphics
import FaceBCore
import Foundation
import Observation
import RoomKit
import simd

/// Small pictures of the catalogue, drawn by a room of their own, one at a time.
@MainActor
@Observable
final class Thumbnails {
    private(set) var images: [String: CGImage] = [:]
    @ObservationIgnored private var scene: RoomScene?

    func load(_ descriptors: [AssetDescriptor]) async {
        for descriptor in descriptors where images[descriptor.id] == nil {
            if Task.isCancelled { return }
            images[descriptor.id] = await draw(descriptor)
        }
    }

    private func draw(_ descriptor: AssetDescriptor) async -> CGImage? {
        guard let bounds = try? await RoomScene.bounds(of: descriptor) else { return nil }
        let scene = scene ?? RoomScene(catalog: [], layout: RoomLayout())
        self.scene = scene
        scene.transparentBackground = true
        scene.catalog = [descriptor]

        let scale = descriptor.defaultScale
        let center = (bounds.low + bounds.high) / 2 * scale + SIMD3(0, 0, 1)
        let radius = length(bounds.high - bounds.low) * scale / 2
        let fieldOfView: Float = 20
        let direction = normalize(descriptor.support == .wall ? SIMD3<Float>(0.25, 0.1, 1) : [0.45, 0.35, 1])
        let distance = radius / sin(fieldOfView * .pi / 360) * 0.92
        scene.layout = RoomLayout(
            objects: [PlacedObject(assetID: descriptor.id, position: [0, 0, 1], support: .floor)],
            customCamera: CameraPose(
                position: center + direction * distance, target: center, fieldOfView: fieldOfView))
        return try? await scene.snapshot(size: CGSize(width: 144, height: 144))
    }
}
