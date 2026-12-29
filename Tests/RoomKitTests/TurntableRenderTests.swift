import CoreGraphics
import FaceBCore
import Foundation
import ImageIO
import Metal
import RealityKit
import Testing

@testable import RoomKit

/// Renders the turntable offscreen. PNGs go to `TURNTABLE_RENDER_DIR`, or to the temporary directory.
@MainActor
@Suite(.serialized, .enabled(if: MTLCreateSystemDefaultDevice() != nil))
struct TurntableRenderTests {
    private struct Shot {
        var name: String
        var eye: SIMD3<Float>
        var target: SIMD3<Float>
        var fov: Float
        var night = false
    }

    private let directory: URL = {
        let path = ProcessInfo.processInfo.environment["TURNTABLE_RENDER_DIR"]
            ?? NSTemporaryDirectory() + "faceb-turntable"
        return URL(fileURLWithPath: path, isDirectory: true)
    }()

    @Test func turntableRendersFromEveryAngle() async throws {
        let turntable = TurntableEntity()
        turntable.setArtwork(sampleCover())
        let now = Date()
        turntable.apply(
            PlaybackState(
                track: Track(id: "a", title: "", artist: "", album: "", duration: 200, sourceBundleID: "test"),
                isPlaying: true, elapsed: 60, timestamp: now),
            at: now)
        turntable.advance(by: 5, reduceMotion: false)

        for shot in [
            Shot(name: "above", eye: [0, 0.95, 0.02], target: [0, 0.1, 0], fov: 32),
            Shot(name: "three-quarter", eye: [0.42, 0.48, 0.66], target: [0, 0.07, 0], fov: 34),
            Shot(name: "low", eye: [-0.50, 0.26, 0.62], target: [0, 0.09, 0], fov: 34),
            Shot(name: "close-up", eye: [0.10, 0.235, 0.20], target: [0.035, 0.125, 0.035], fov: 34),
            Shot(name: "arm-base", eye: [0.36, 0.27, 0.10], target: [0.155, 0.13, -0.08], fov: 34),
            Shot(name: "night", eye: [0.42, 0.48, 0.66], target: [0, 0.07, 0], fov: 34, night: true),
        ] {
            try await render([turntable], shot)
        }
    }

    @Test func turntableAtRestRenders() async throws {
        let turntable = TurntableEntity()
        turntable.advance(by: 1, reduceMotion: false)
        try await render(
            [turntable], Shot(name: "rest", eye: [0.42, 0.48, 0.66], target: [0, 0.07, 0], fov: 34))
    }

    @Test func artworkCrossfades() async throws {
        let turntable = TurntableEntity()
        turntable.setArtwork(sampleCover())
        turntable.advance(by: 0.4, reduceMotion: true)
        let shot = Shot(name: "crossfade", eye: [-0.055, 0.36, 0.05], target: [-0.055, 0.12, 0], fov: 34)
        try await render([turntable], shot)
    }

    @Test func sleevesRender() async throws {
        let first = SleeveEntity(size: 0.315)
        first.setArtwork(sampleCover())
        first.position.x = -0.19
        first.orientation = simd_quatf(angle: 0.25, axis: [0, 1, 0])
        let second = SleeveEntity(size: 0.315)
        second.setPlaceholder(symbol: "questionmark")
        second.position.x = 0.19
        second.orientation = simd_quatf(angle: -0.35, axis: [0, 1, 0])
        let bounds = second.visualBounds(relativeTo: second)
        #expect(abs(bounds.min.y) < 1e-4)
        #expect(abs(bounds.max.y - 0.315) < 1e-4)
        try await render([first, second], Shot(name: "sleeves", eye: [0.1, 0.32, 1.0], target: [0, 0.15, 0], fov: 38))
        try await render([second], Shot(name: "sleeve-edge", eye: [0.42, 0.36, 0.20], target: [0.33, 0.29, 0.04], fov: 34))
    }

    @Test func boundsMatchTheAnnouncedDimensions() {
        let bounds = TurntableEntity().visualBounds(relativeTo: nil)
        #expect(abs(bounds.min.y) < 1e-4)
        #expect(abs(bounds.extents.x - 0.45) < 1e-3)
        #expect(abs(bounds.extents.z - 0.36) < 1e-3)
        #expect(bounds.max.y < 0.18)
    }

    // MARK: Offscreen rendering

    private func render(_ entities: [Entity], _ shot: Shot) async throws {
        let (width, height) = (1600, 1000)
        let renderer = try RealityRenderer()
        let root = Entity()
        entities.forEach { root.addChild($0) }

        let table = ModelEntity(
            mesh: TurntableMesh.resource(TurntableMesh.roundedBox([1.6, 0.03, 0.7], corner: 0.01, bevel: 0.003)),
            materials: Array(
                repeating: TurntableMaterials.solid(TurntableMaterials.rgb(0.62, 0.58, 0.52), roughness: 0.55), count: 3))
        table.position.y = -0.015
        root.addChild(table)

        let sun = DirectionalLight()
        sun.light.intensity = shot.night ? 250 : 2200
        sun.light.color = shot.night ? .init(red: 1, green: 0.72, blue: 0.45, alpha: 1) : .init(white: 1, alpha: 1)
        sun.shadow = DirectionalLightComponent.Shadow(maximumDistance: 1.5, depthBias: 0.6)
        sun.look(at: .zero, from: [-1.0, 1.7, 0.5], relativeTo: nil)
        root.addChild(sun)

        let camera = PerspectiveCamera()
        camera.camera.fieldOfViewInDegrees = shot.fov
        camera.camera.near = 0.01
        camera.look(at: shot.target, from: shot.eye, relativeTo: nil)
        root.addChild(camera)

        renderer.entities.append(root)
        renderer.activeCamera = camera
        renderer.lighting.resource = try await EnvironmentResource(equirectangular: room(night: shot.night))
        renderer.cameraSettings.antialiasing = .multisample4X
        renderer.cameraSettings.colorBackground = .color(CGColor(gray: shot.night ? 0.03 : 0.40, alpha: 1))

        let device = try #require(MTLCreateSystemDefaultDevice())
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm_srgb, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        let texture = try #require(device.makeTexture(descriptor: descriptor))
        let output = try RealityRenderer.CameraOutput(.singleProjection(colorTexture: texture))
        for _ in 0..<3 {
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                do {
                    try renderer.updateAndRender(
                        deltaTime: 1.0 / 60, cameraOutput: output, onComplete: { _ in done.resume() })
                } catch {
                    Issue.record(error)
                    done.resume()
                }
            }
        }
        entities.forEach { $0.removeFromParent() }

        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        texture.getBytes(
            &pixels, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        #expect(Set(pixels).count > 100)

        let info = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let image = try #require(
            pixels.withUnsafeMutableBytes {
                CGContext(
                    data: $0.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info)?.makeImage()
            })
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(shot.name + ".png")
        let destination = try #require(
            CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
    }

    /// Living room stand-in: warm walls, a large window on the left, a lamp on the right.
    private func room(night: Bool) throws -> CGImage {
        let (width, height) = (1024, 512)
        var pixels = [Float](repeating: 1, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let u = Float(x) / Float(width), v = Float(y) / Float(height)
                var color = v < 0.5
                    ? SIMD3<Float>(0.44, 0.41, 0.37) * (0.7 + 0.8 * (0.5 - v))
                    : SIMD3<Float>(0.13, 0.09, 0.06) * (1.2 - v)
                let furniture = [(0.36, 0.45, 0.30), (0.52, 0.70, 0.42), (0.86, 0.94, 0.22)] as [(Float, Float, Float)]
                if v < 0.52, furniture.contains(where: { $0.0 < u && u < $0.1 && v > $0.2 }) {
                    color = SIMD3(0.055, 0.045, 0.04)
                }
                if night { color *= 0.12 }
                let inWindow = (0.16..<0.32).contains(u) && (0.20..<0.47).contains(v)
                let bar = abs(u - 0.24) < 0.004 || abs(v - 0.34) < 0.006
                if inWindow && !bar {
                    color = night ? SIMD3(0.10, 0.14, 0.25) : SIMD3(7.5, 8.2, 9.0)
                }
                let lamp = exp(-(pow((u - 0.78) / 0.035, 2) + pow((v - 0.33) / 0.06, 2)))
                color += SIMD3(1.0, 0.68, 0.38) * lamp * (night ? 9 : 2)
                for i in 0..<3 { pixels[(y * width + x) * 4 + i] = color[i] }
            }
        }
        let provider = try #require(CGDataProvider(data: pixels.withUnsafeBytes { Data($0) } as CFData))
        return try #require(
            CGImage(
                width: width, height: height, bitsPerComponent: 32, bitsPerPixel: 128, bytesPerRow: width * 16,
                space: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!,
                bitmapInfo: CGBitmapInfo(
                    rawValue: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.floatComponents.rawValue
                        | CGBitmapInfo.byteOrder32Little.rawValue),
                provider: provider, decode: nil, shouldInterpolate: false,
                intent: .defaultIntent))
    }

    /// Abstract cover. The dark bar marks the top, the disc sits at the right.
    private func sampleCover() -> CGImage {
        let context = Raster.context(width: 800, height: 800)
        context.setFillColor(CGColor(srgbRed: 0.12, green: 0.33, blue: 0.36, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 800, height: 800))
        context.setFillColor(CGColor(srgbRed: 0.93, green: 0.76, blue: 0.50, alpha: 1))
        context.fillEllipse(in: CGRect(x: 360, y: 260, width: 360, height: 360))
        context.setFillColor(CGColor(srgbRed: 0.80, green: 0.34, blue: 0.24, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 800, height: 230))
        context.setFillColor(CGColor(gray: 0.06, alpha: 1))
        context.fill(CGRect(x: 60, y: 700, width: 420, height: 40))
        return context.makeImage()!
    }
}
