import CoreGraphics
import FaceBCore
import Foundation
import Metal
import simd

/// Draws the images of a pack with the covers, the record label and the arm of the moment.
@MainActor
final class RealisticRenderer {
    static let pixelFormat = MTLPixelFormat.bgra8Unorm
    typealias Light = RealisticPack.Light

    struct Uniforms {
        typealias Four = (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)
        typealias Twelve = (Four, Four, Four)
        private static let four: Four = (.zero, .zero, .zero, .zero)
        private static let twelve: Twelve = (four, four, four)

        var origin = SIMD2<Float>.zero
        var step = SIMD2<Float>.one
        var size = SIMD2<Float>.one
        private var padding = SIMD2<Float>.zero
        var labelRect = SIMD4<Float>.zero
        var light = SIMD4<Float>.zero
        var spin = SIMD4<Float>(1, 0, 1, 1)
        var exposure = SIMD4<Float>(1, 0, 0, 0)
        var lampTint = SIMD4<Float>(1, 1, 1, 0)
        var counts = SIMD4<Float>.zero
        var armWeight = SIMD4<Float>.zero
        var armRect = Uniforms.twelve
        var fades = (Uniforms.twelve, Uniforms.twelve, Uniforms.twelve)
        var labelH = (SIMD4<Float>.zero, SIMD4<Float>.zero, SIMD4<Float>.zero)
        var quadH = (
            Uniforms.twelve, Uniforms.twelve, Uniforms.twelve, Uniforms.twelve, Uniforms.twelve, Uniforms.twelve,
            Uniforms.twelve, Uniforms.twelve, Uniforms.twelve)

        /// Covers and pictures in one image, as in the shader.
        static let maxQuads = 36

        static func set<T>(_ field: inout T, _ index: Int, _ value: SIMD4<Float>) {
            withUnsafeMutableBytes(of: &field) {
                $0.storeBytes(of: value, toByteOffset: index * MemoryLayout<SIMD4<Float>>.stride, as: SIMD4<Float>.self)
            }
        }
    }

    let device: any MTLDevice
    let queue: any MTLCommandQueue
    let images: RealisticImages
    private let pipeline: any MTLRenderPipelineState
    private let tone: any MTLTexture
    let blank: any MTLTexture

    init?(pack: RealisticPack) {
        guard
            let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
            let library = try? device.makeLibrary(source: RealisticShader.source, options: nil)
        else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "roomVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "roomFragment")
        let target = descriptor.colorAttachments[0]!
        target.pixelFormat = Self.pixelFormat
        target.isBlendingEnabled = true
        (target.sourceRGBBlendFactor, target.sourceAlphaBlendFactor) = (.one, .one)
        (target.destinationRGBBlendFactor, target.destinationAlphaBlendFactor) = (.oneMinusSourceAlpha, .oneMinusSourceAlpha)
        let images = RealisticImages(device: device)
        let black = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false)
        guard
            let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor),
            let tone = images.tone(pack.directory.appendingPathComponent("tone.png")),
            let blank = device.makeTexture(descriptor: black)
        else { return nil }
        blank.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: [UInt32(0)], bytesPerRow: 4)
        (self.device, self.queue, self.images, self.pipeline, self.tone, self.blank) =
            (device, queue, images, pipeline, tone, blank)
    }

    func drawAndWait(_ passes: [Pass], into target: any MTLTexture) -> Bool {
        guard let buffer = draw(passes, into: target) else { return false }
        buffer.waitUntilCompleted()
        return buffer.status == .completed
    }

    static let textureCount = 30 + 2 * (Uniforms.maxQuads + 1)

    struct Pass {
        var uniforms: Uniforms
        /// `textureCount` textures, in the order of the shader.
        var textures: [(any MTLTexture)?]
    }

    func draw(_ passes: [Pass], into target: any MTLTexture, present drawable: (any MTLDrawable)? = nil) -> (any MTLCommandBuffer)? {
        let descriptor = MTLRenderPassDescriptor()
        descriptor.colorAttachments[0].texture = target
        descriptor.colorAttachments[0].loadAction = .clear
        descriptor.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        descriptor.colorAttachments[0].storeAction = .store
        guard let buffer = queue.makeCommandBuffer(), let encoder = buffer.makeRenderCommandEncoder(descriptor: descriptor)
        else { return nil }
        encoder.setRenderPipelineState(pipeline)
        for pass in passes {
            var uniforms = pass.uniforms
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
            for (i, texture) in pass.textures.enumerated() { encoder.setFragmentTexture(texture ?? blank, index: i) }
            encoder.setFragmentTexture(tone, index: Self.textureCount)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        encoder.endEncoding()
        if let drawable { buffer.present(drawable) }
        buffer.commit()
        return buffer
    }
}

/// Textures of one framing, loaded when they are needed.
@MainActor
final class RealisticFrame {
    typealias Light = RealisticPack.Light

    enum Arm: Hashable, Sendable {
        case rest
        case lowered(Int)
        case raised(Int)

        var name: String {
            switch self {
            case .rest: "rest"
            case .lowered(let i): String(format: "low%02d", i)
            case .raised(let i): String(format: "up%02d", i)
            }
        }
    }

    struct Room: @unchecked Sendable {
        var base: any MTLTexture
        var gain: any MTLTexture
    }

    struct Position: Sendable {
        var delta: RealisticImages.Patch
        var label: RealisticImages.Patch
    }

    private struct Key: Hashable {
        var light: Light
        var arm: Arm
    }

    let framing: CameraFraming
    let view: RealisticPack.View
    private let pack: RealisticPack
    private let images: RealisticImages
    private(set) var rooms: [Light: Room] = [:]
    private var positions: [Key: Position] = [:]
    private var pending: [Key: Task<Void, Never>] = [:]

    init(_ framing: CameraFraming, _ pack: RealisticPack, _ images: RealisticImages) {
        self.framing = framing
        view = pack.views[framing]!
        self.pack = pack
        self.images = images
    }

    func load(_ lights: [Light]) async {
        for light in lights where rooms[light] == nil {
            let images = images
            let (base, gain) = (pack.url(framing, light, ".base"), pack.url(framing, light, ".gain"))
            let room = await Task.detached(priority: .userInitiated) { () -> Room? in
                async let first = images.full(base).map { Room(base: $0, gain: $0) }
                async let second = images.full(gain).map { Room(base: $0, gain: $0) }
                guard let first = await first, let second = await second else { return nil }
                return Room(base: first.base, gain: second.gain)
            }.value
            guard let room else {
                RoomAssets.log.error("Cannot read \(base.lastPathComponent, privacy: .public)")
                continue
            }
            rooms[light] = room
        }
    }

    func has(_ lights: [Light]) -> Bool { lights.allSatisfy { rooms[$0] != nil } }

    func drop(except lights: [Light]) {
        rooms = rooms.filter { lights.contains($0.key) }
        positions = positions.filter { lights.contains($0.key.light) }
    }

    /// `nil` while it loads.
    func position(_ arm: Arm, _ light: Light) -> Position? { positions[Key(light: light, arm: arm)] }

    func load(_ arm: Arm, _ light: Light) async {
        let key = Key(light: light, arm: arm)
        guard positions[key] == nil else { return }
        if let task = pending[key] { return await task.value }
        let images = images
        let stem = "-\(arm.name)"
        let (delta, label) = (pack.url(framing, light, stem + ".delta"), pack.url(framing, light, stem + ".label"))
        let task = Task {
            let position = await Task.detached(priority: .userInitiated) { () -> Position? in
                guard let d = images.patch(delta, trimmed: true), let l = images.patch(label, trimmed: false)
                else { return nil }
                return Position(delta: d, label: l)
            }.value
            positions[key] = position
            pending[key] = nil
        }
        pending[key] = task
        await task.value
    }

    /// Positions along the groove are only kept close to the arm.
    func trim(around arms: [Arm]) {
        let near = arms.compactMap { if case .lowered(let i) = $0 { i } else { nil } }
        guard !near.isEmpty else { return }
        positions = positions.filter { key, _ in
            if case .lowered(let i) = key.arm { near.contains { abs($0 - i) <= 1 } } else { true }
        }
    }
}
