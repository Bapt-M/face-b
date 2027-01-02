import AppKit
import CoreGraphics
import RealityKit
import simd

/// Sun through the blinds, ambient light of the room, and the crossfade between day and night.
@MainActor
final class RoomLighting: Entity {
    /// From the room towards the sun.
    private static let sunDirection = normalize(SIMD3<Float>(-1.15, 1.0, 1.55))
    private static let focus = SIMD3<Float>(0.0, 0.95, 0.15)
    private static let sunIntensity: Float = 3400

    private let sun = DirectionalLight()
    private let ambient = Entity()
    private let blinds = Entity()
    private var branches: [(entity: Entity, rest: simd_quatf, phase: Float)] = []
    private var environments: (day: EnvironmentResource, night: EnvironmentResource)?
    private var time: Float = 0

    /// 0 for day, 1 for night.
    var night: Float = 0 {
        didSet { if night != oldValue { applyNight() } }
    }

    required init() {
        super.init()
        name = "lighting"
        addChild(ambient)

        sun.light.color = NSColor(srgbRed: 1, green: 0.87, blue: 0.69, alpha: 1)
        sun.shadow = DirectionalLightComponent.Shadow(
            shadowProjection: .fixed(zNear: 0.1, zFar: 12, orthographicScale: 9), depthBias: 0.6,
            cullMode: DirectionalLightComponent.Shadow.ShadowMapCullMode.none)
        sun.look(at: Self.focus, from: Self.focus + Self.sunDirection * 4, relativeTo: nil)
        addChild(sun)
        buildBlinds()
        applyNight()
    }

    func load() async {
        environments = await RoomEnvironments.shared.load()
        applyNight()
    }

    /// Everything under `entity` receives the ambient light.
    func illuminate(_ entity: Entity) {
        entity.components.set(ImageBasedLightReceiverComponent(imageBasedLight: ambient))
    }

    func sway(by dt: Float) {
        time += dt
        for branch in branches {
            let angle = 0.030 * sin(time * 0.55 + branch.phase) + 0.014 * sin(time * 1.31 + branch.phase * 2.3)
            branch.entity.orientation = branch.rest * simd_quatf(angle: angle, axis: [0, 0, 1])
        }
        blinds.position.y = Self.blindsPosition.y + 0.004 * sin(time * 0.21)
    }

    private func applyNight() {
        sun.light.intensity = Self.sunIntensity * pow(1 - night, 2)
        sun.isEnabled = night < 1
        guard let environments else { return }
        let source: ImageBasedLightComponent.Source = switch night {
        case 0: .single(environments.day)
        case 1: .single(environments.night)
        default: .blend(environments.day, environments.night, night)
        }
        ambient.components.set(ImageBasedLightComponent(source: source, intensityExponent: 0.75 + 0.05 * night))
    }

    // MARK: Blinds

    private static let blindsPosition = focus + sunDirection * 2.6

    /// Seen from the room, every face is turned away and culled: only its shadow is visible.
    private func buildBlinds() {
        blinds.position = Self.blindsPosition
        blinds.orientation = RoomCamera.look(along: -Self.sunDirection)
        addChild(blinds)

        var shapes = Silhouette()
        let window = SIMD2<Float>(1.55, 1.12)
        let far: Float = 6
        shapes.rectangle([-far, window.y], [far, far])
        shapes.rectangle([-far, -far], [far, -window.y])
        shapes.rectangle([-far, -window.y], [-window.x, window.y])
        shapes.rectangle([window.x, -window.y], [far, window.y])
        let pitch: Float = 0.092
        var y = -window.y
        while y < window.y {
            shapes.rectangle([-window.x, y], [window.x, y + pitch * 0.40])
            y += pitch
        }
        for x in [-0.95, 0, 0.95] as [Float] { shapes.rectangle([x - 0.006, -window.y], [x + 0.006, window.y]) }
        blinds.addChild(shapes.entity())

        for (index, branch) in [
            (SIMD2<Float>(1.75, 1.25), Float(2.62), Float(1.35)), (SIMD2(1.80, 0.35), Float(2.95), Float(1.05)),
            (SIMD2(0.75, 1.40), Float(-2.10), Float(0.75)),
        ].enumerated() {
            let entity = Self.branch(length: branch.2, seed: Float(index)).entity()
            entity.position = [branch.0.x, branch.0.y, 0.12]
            entity.orientation = simd_quatf(angle: branch.1, axis: [0, 0, 1])
            blinds.addChild(entity)
            branches.append((entity, entity.orientation, Float(index) * 2.1))
        }
    }

    private static func branch(length: Float, seed: Float) -> Silhouette {
        var shape = Silhouette()
        shape.rectangle([0, -0.006], [length, 0.006])
        let count = Int(length / 0.085)
        for i in 1...count {
            let x = Float(i) * 0.085, side: Float = i % 2 == 0 ? 1 : -1
            let jitter = sin(Float(i) * 12.9898 + seed * 78.2)
            let size = 0.20 + 0.05 * jitter - 0.06 * Float(i) / Float(count)
            shape.leaf(at: [x, 0], angle: side * (0.75 + 0.28 * jitter), length: size, width: size * 0.36)
        }
        return shape
    }
}

/// Flat shapes that only exist to cast a shadow. They face -Z.
private struct Silhouette {
    private var positions: [SIMD3<Float>] = []
    private var indices: [UInt32] = []

    mutating func rectangle(_ low: SIMD2<Float>, _ high: SIMD2<Float>) {
        fan([low, [high.x, low.y], high, [low.x, high.y]])
    }

    mutating func leaf(at origin: SIMD2<Float>, angle: Float, length: Float, width: Float) {
        let along = SIMD2(cos(angle), sin(angle)), across = SIMD2(-along.y, along.x)
        let steps = 7
        var outline: [SIMD2<Float>] = []
        for i in 0..<(2 * steps) {
            let t = i <= steps ? Float(i) / Float(steps) : Float(2 * steps - i) / Float(steps)
            let half = width * sin(.pi * pow(t, 0.8)) / 2
            outline.append(origin + along * (t * length) + across * (i <= steps ? -half : half))
        }
        fan(outline)
    }

    /// Counter-clockwise polygon, star-shaped around its first point.
    private mutating func fan(_ polygon: [SIMD2<Float>]) {
        let first = UInt32(positions.count)
        positions += polygon.map { [$0.x, $0.y, 0] }
        for i in 1..<UInt32(polygon.count - 1) { indices += [first, first + i + 1, first + i] }
    }

    @MainActor
    func entity() -> ModelEntity {
        var descriptor = MeshDescriptor(name: "silhouette")
        descriptor.positions = MeshBuffer(positions)
        descriptor.normals = MeshBuffer(positions.map { _ in SIMD3<Float>(0, 0, -1) })
        descriptor.primitives = .triangles(indices)
        guard let mesh = try? MeshResource.generate(from: [descriptor]) else { return ModelEntity() }
        return ModelEntity(mesh: mesh, materials: [TurntableMaterials.felt])
    }
}

/// Procedural surroundings, only seen in reflections and as ambient light. Shared by every room.
@MainActor
private final class RoomEnvironments {
    static let shared = RoomEnvironments()

    private var task: Task<(EnvironmentResource, EnvironmentResource)?, Never>?

    func load() async -> (day: EnvironmentResource, night: EnvironmentResource)? {
        let task = self.task ?? Task {
            async let day = Self.image(night: false)
            async let night = Self.image(night: true)
            guard let dayImage = await day, let nightImage = await night else { return nil }
            do {
                return (
                    try await EnvironmentResource(equirectangular: dayImage),
                    try await EnvironmentResource(equirectangular: nightImage)
                )
            } catch {
                RoomAssets.log.error("Cannot create the ambient light: \(error.localizedDescription, privacy: .public)")
                return nil
            }
        }
        self.task = task
        return await task.value
    }

    /// Longitude 0 is behind the camera side of the room; the window is on the left, the lamp near it.
    private nonisolated static func image(night: Bool) async -> CGImage? {
        let (width, height) = (512, 256)
        var pixels = [Float](repeating: 1, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let u = Float(x) / Float(width), v = Float(y) / Float(height)
                var color = v < 0.5
                    ? SIMD3<Float>(0.66, 0.56, 0.44) * (0.75 + 0.7 * (0.5 - v))
                    : SIMD3<Float>(0.24, 0.165, 0.11) * (1.2 - v)
                let furniture = [(0.36, 0.45, 0.30), (0.52, 0.70, 0.42), (0.86, 0.94, 0.22)] as [(Float, Float, Float)]
                if v < 0.52, furniture.contains(where: { $0.0 < u && u < $0.1 && v > $0.2 }) {
                    color = SIMD3(0.07, 0.055, 0.045)
                }
                if night { color *= SIMD3(0.135, 0.096, 0.066) }
                let inWindow = (0.16..<0.32).contains(u) && (0.20..<0.47).contains(v)
                let bar = abs(u - 0.24) < 0.004 || abs(v - 0.34) < 0.006
                if inWindow && !bar { color = night ? SIMD3(0.10, 0.14, 0.24) : SIMD3(7.5, 7.4, 7.0) }
                if night {
                    let lamp = exp(-(pow((u - 0.10) / 0.03, 2) + pow((v - 0.36) / 0.05, 2)))
                    color += SIMD3(1.0, 0.60, 0.28) * lamp * 5
                }
                for i in 0..<3 { pixels[(y * width + x) * 4 + i] = color[i] }
            }
        }
        guard
            let provider = CGDataProvider(data: pixels.withUnsafeBytes { Data($0) } as CFData),
            let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)
        else { return nil }
        return CGImage(
            width: width, height: height, bitsPerComponent: 32, bitsPerPixel: 128, bytesPerRow: width * 16,
            space: space,
            bitmapInfo: CGBitmapInfo(
                rawValue: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.floatComponents.rawValue
                    | CGBitmapInfo.byteOrder32Little.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}

/// Light of a lamp model: any catalog model with an entity named "bulb".
@MainActor
final class LampLight: Entity {
    static let ownColor = CoverLight.linear([1, 0.66, 0.34])
    private var bulbs: [ModelEntity] = []
    private var glass: [ModelEntity] = []
    private let glow = PointLight()
    private var beam: SpotLight?

    /// 0 when off, 1 when on.
    var level: Float = 0 {
        didSet { if level != oldValue { applyLevel() } }
    }

    /// Linear. It may go over 1: the excess makes the light stronger.
    var color = LampLight.ownColor {
        didSet { if color != oldValue { applyLevel() } }
    }

    required init() { super.init() }

    /// `direction` is where the shade opens, `nil` for a bare flame.
    convenience init?(in model: Entity, direction: SIMD3<Float>?) {
        guard let bulb = model.findEntity(named: "bulb") else { return nil }
        self.init()
        let centre = bulb.visualBounds(relativeTo: model).center
        position = centre
        func models(_ entity: Entity) -> [ModelEntity] {
            [entity as? ModelEntity].compactMap { $0 } + entity.children.flatMap(models)
        }
        bulbs = models(bulb)
        glass = model.findEntity(named: "glass").map(models) ?? []

        glow.light.attenuationRadius = 5
        addChild(glow)
        if let direction {
            glow.position = normalize(direction) * 0.10
            let beam = SpotLight()
            beam.light.innerAngleInDegrees = 34
            beam.light.outerAngleInDegrees = 74
            beam.light.attenuationRadius = 7
            beam.shadow = SpotLightComponent.Shadow()
            beam.orientation = RoomCamera.look(along: direction)
            addChild(beam)
            self.beam = beam
        }
        applyLevel()
    }

    private func applyLevel() {
        isEnabled = level > 0
        let strength = color.max()
        func display(_ color: SIMD3<Float>) -> NSColor {
            let c = CoverLight.encoded(color)
            return NSColor(srgbRed: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1)
        }
        let light = display(color / strength)
        glow.light.color = light
        beam?.light.color = light
        glow.light.intensity = level * strength * (beam == nil ? 7000 : 4200)
        beam?.light.intensity = level * strength * 52000
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: NSColor(srgbRed: 0.93, green: 0.90, blue: 0.82, alpha: 1))
        material.roughness = 0.3
        material.emissiveColor = .init(color: display(color / strength * 0.87 + 0.13))
        material.emissiveIntensity = level * 6
        func paint(_ entities: [ModelEntity], _ material: PhysicallyBasedMaterial) {
            for entity in entities {
                entity.model?.materials = Array(repeating: material, count: entity.model?.materials.count ?? 1)
            }
        }
        paint(bulbs, material)
        material.roughness = 0.06
        material.emissiveIntensity = level * 1.4
        material.blending = .transparent(opacity: .init(floatLiteral: 0.22))
        paint(glass, material)
    }
}
