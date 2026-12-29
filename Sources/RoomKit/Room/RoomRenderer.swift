import CoreGraphics
import Metal
import QuartzCore
import RealityKit

/// Draws the room into Metal textures. Used for the screen and for offscreen images alike.
@MainActor
final class RoomRenderer {
    static let pixelFormat = MTLPixelFormat.bgra8Unorm_srgb

    let device: any MTLDevice
    private let renderer: RealityRenderer

    init?(root: Entity, camera: Entity) {
        guard let device = MTLCreateSystemDefaultDevice(), let renderer = try? RealityRenderer() else {
            RoomAssets.log.error("Metal is not available")
            return nil
        }
        self.device = device
        self.renderer = renderer
        renderer.entities.append(root)
        renderer.activeCamera = camera
        renderer.cameraSettings.antialiasing = .multisample4X
        isOpaque = true
        applyBackground()
    }

    var isOpaque: Bool {
        didSet { if isOpaque != oldValue { applyBackground() } }
    }

    private func applyBackground() {
        renderer.cameraSettings.colorBackground = .color(CGColor(gray: 0, alpha: isOpaque ? 1 : 0))
    }

    func draw(into texture: any MTLTexture, deltaTime: Double, onComplete: @escaping @Sendable () -> Void) throws {
        let output = try RealityRenderer.CameraOutput(.singleProjection(colorTexture: texture))
        try renderer.updateAndRender(deltaTime: deltaTime, cameraOutput: output, onComplete: { _ in onComplete() })
    }
}

public enum RoomSnapshotError: Error {
    case invalidSize
    case rendererUnavailable
}

extension RoomScene {
    /// Offscreen image of the room, `size` in pixels, once everything is loaded.
    /// Running transitions jump to their end. Works while paused.
    public func snapshot(size: CGSize) async throws -> CGImage {
        guard size.width >= 1, size.height >= 1, size.width <= 16384, size.height <= 16384 else {
            throw RoomSnapshotError.invalidSize
        }
        await waitUntilLoaded()
        finishTransitions()
        guard let renderer else { throw RoomSnapshotError.rendererUnavailable }
        let (width, height) = (Int(size.width), Int(size.height))
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: RoomRenderer.pixelFormat, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        guard let texture = renderer.device.makeTexture(descriptor: descriptor) else {
            throw RoomSnapshotError.rendererUnavailable
        }
        let screenAspect = viewAspect
        defer {
            viewAspect = screenAspect
            setNeedsDisplay()
        }
        renderer.isOpaque = !transparentBackground
        // Meshes, textures and shadows reach the renderer over several frames.
        for _ in 0..<4 {
            poseCamera(aspect: Float(width) / Float(height))
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
                do {
                    try renderer.draw(into: texture, deltaTime: 1.0 / 30) { done.resume() }
                } catch {
                    done.resume(throwing: error)
                }
            }
        }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        texture.getBytes(
            &pixels, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        let alpha: CGImageAlphaInfo = transparentBackground ? .premultipliedFirst : .noneSkipFirst
        let image = pixels.withUnsafeMutableBytes {
            CGContext(
                data: $0.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: alpha.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)?.makeImage()
        }
        guard let image else { throw RoomSnapshotError.rendererUnavailable }
        return image
    }
}
