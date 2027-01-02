import CoreGraphics
import FaceBCore
import Foundation
import RealityKit

/// Positions of the small parts on the deck, as (x, z).
enum TurntableLayout {
    static let button = SIMD2<Float>(-0.190, 0.145)
    static let lamp = SIMD2<Float>(-0.160, 0.155)
    static let adapter = SIMD2<Float>(-0.188, -0.142)
    static let lever = SIMD2<Float>(0.200, -0.058)
    static let armRest = SIMD2<Float>(TurntableGeometry.pivot.x + 0.0005, TurntableGeometry.pivot.y + 0.085)
}

/// Record player, 0.45 x 0.36 m. Origin at the centre of the base, Y up, front facing +Z.
@MainActor
public final class TurntableEntity: Entity {
    private static let fadeDuration = 0.8

    private var motion = TurntableMotion()
    private let spinning = Entity()
    private let armYaw = Entity()
    private let armPitch = Entity()
    private let label = ModelEntity()
    private let incomingLabel = ModelEntity()
    private let lamp = ModelEntity()

    private var artwork: CGImage?
    private var incoming: TextureResource?
    private var queued: TextureResource?
    private var fade = 0.0

    public required convenience init() { self.init(paleDeck: false) }

    init(paleDeck: Bool) {
        super.init()
        name = "turntable"
        buildPlinth(paleDeck ? Look.paleDeck : Look.walnut)
        buildPlatter()
        buildTonearm()
        buildControls()
        pose()
    }

    /// Shows an album cover on the centre label, or a plain label when `nil`. `advance` drives the crossfade.
    public func setArtwork(_ image: CGImage?) {
        guard image !== artwork else { return }
        artwork = image
        let texture = image.flatMap { TurntableTextures.artwork($0, side: 1024) } ?? TurntableTextures.plainLabel
        if incoming == nil {
            beginFade(to: texture)
        } else {
            queued = texture
        }
    }

    public func apply(_ state: PlaybackState, at date: Date) {
        let wasSpinning = motion.isSpinning
        motion.apply(state, at: date)
        if motion.isSpinning != wasSpinning {
            lamp.model?.materials = [TurntableMaterials.lamp(isOn: motion.isSpinning)]
        }
    }

    /// `dt` is the real time elapsed since the previous call.
    public func advance(by dt: TimeInterval, reduceMotion: Bool) {
        motion.advance(by: dt, reduceMotion: reduceMotion)
        pose()
        advanceFade(by: dt)
    }

    private func pose() {
        spinning.orientation = simd_quatf(angle: -Float(motion.platterAngle) * .pi / 180, axis: [0, 1, 0])
        armYaw.orientation = simd_quatf(angle: Float(motion.armYaw), axis: [0, 1, 0])
        armPitch.orientation = simd_quatf(
            angle: -Float(motion.lift * TurntableGeometry.raisedPitch), axis: [1, 0, 0])
    }

    private func beginFade(to texture: TextureResource) {
        incoming = texture
        fade = 0
        incomingLabel.model?.materials = [TurntableMaterials.label(texture)]
        incomingLabel.components.set(OpacityComponent(opacity: 0))
        incomingLabel.isEnabled = true
    }

    private func advanceFade(by dt: TimeInterval) {
        guard let texture = incoming, dt > 0 else { return }
        fade += dt / Self.fadeDuration
        guard fade >= 1 else {
            incomingLabel.components.set(OpacityComponent(opacity: Float(fade * fade * (3 - 2 * fade))))
            return
        }
        label.model?.materials = [TurntableMaterials.label(texture)]
        incomingLabel.isEnabled = false
        incoming = nil
        if let next = queued {
            queued = nil
            beginFade(to: next)
        }
    }
}

// MARK: - Construction

extension TurntableEntity {
    private typealias Mesh = TurntableMesh
    private typealias Look = TurntableMaterials
    private typealias G = TurntableGeometry

    @discardableResult
    private func add(
        _ parts: [TurntableMesh], _ materials: [any Material], to parent: Entity, at position: SIMD3<Float> = .zero,
        name: String = ""
    ) -> ModelEntity {
        let entity = ModelEntity(mesh: Mesh.resource(parts), materials: materials)
        entity.position = position
        entity.name = name
        parent.addChild(entity)
        return entity
    }

    /// Upright turned part: radius, height and edge radius, standing on y = 0.
    private static func disc(
        _ radius: Float, _ height: Float, _ fillet: Float, segments: Int = 64
    ) -> TurntableMesh {
        .lathe([.init(0, height), .init(radius, height, fillet), .init(radius, 0)], segments: segments)
    }

    private func buildPlinth(_ deck: PhysicallyBasedMaterial) {
        let height = G.plinthSize.y - G.footHeight
        let body = Mesh.roundedBox(
            SIMD3(G.plinthSize.x, height, G.plinthSize.z), corner: 0.022, bevel: 0.0045, cornerSteps: 14,
            tile: TurntableTextures.walnutSize.x
        ).map { $0.mapped(scale: 1 / TurntableTextures.walnutSize, offset: SIMD2(0.5, 0.5)) }
        add(body, [Look.walnut, deck, Look.blackPlastic], to: self,
            at: [0, G.footHeight + height / 2, 0], name: "plinth")
        add([.plane(width: G.plinthSize.x, depth: G.plinthSize.z)], [Look.deckShadow], to: self,
            at: [0, G.deckY + 0.00015, 0], name: "contactShadows")

        for (x, z) in [(-1, -1), (1, -1), (-1, 1), (1, 1)] as [(Float, Float)] {
            let foot = Entity()
            foot.position = [x * 0.178, 0, z * 0.133]
            addChild(foot)
            add([.lathe([.init(0, 0.0175), .init(0.024, 0.0175, 0.001), .init(0.024, 0.004, 0.0012),
                         .init(0.018, 0.004)])], [Look.satinAluminium], to: foot)
            add([Self.disc(0.0205, 0.0045, 0)], [Look.rubber], to: foot)
        }
    }

    private func buildPlatter() {
        spinning.name = "platter"
        spinning.position = [G.spindle.x, 0, G.spindle.y]
        addChild(spinning)

        let (r, top, bottom) = (G.platterRadius, G.platterTopY, G.platterBottomY)
        add([.lathe([.init(0.02, top), .init(r, top, 0.0011), .init(r, top - 0.0065, 0.0005),
                     .init(r - 0.0012, top - 0.0070, 0.0003), .init(r - 0.0012, top - 0.0082, 0.0003),
                     .init(r, top - 0.0087, 0.0005), .init(r, bottom + 0.003, 0.0012),
                     .init(r - 0.004, bottom), .init(0.05, bottom)],
                    segments: 256)],
            [Look.turnedAluminium], to: spinning)
        add([Self.disc(0.06, 0.005, 0)], [Look.blackPlastic], to: spinning, at: [0, G.deckY, 0])
        add([Self.disc(0.1455, G.recordBottomY - top, 0.0004, segments: 192)], [Look.felt], to: spinning,
            at: [0, top, 0])

        let (edge, face) = (G.recordRadius, G.recordTopY)
        add([.lathe([.init(0.003, face), .init(0.1462, face, 0.002), .init(0.1476, face + 0.00035, 0.0015),
                     .init(edge, face + 0.0003, 0.0008), .init(edge, G.recordBottomY, 0.0008),
                     .init(0.14, G.recordBottomY)],
                    segments: 256) { angle, radius, _ in SIMD2(angle / (2 * .pi), (radius - 0.05) / 0.1) }],
            [Look.vinyl], to: spinning, name: "record")

        let disc = Mesh.lathe(
            [.init(0.0037, 0.00025), .init(0.0150, 0.00025, 0.0004), .init(0.0156, 0.00005, 0.0004),
             .init(0.0164, 0.00005, 0.0004), .init(0.0170, 0.00025, 0.0004),
             .init(G.labelRadius, 0.00025, 0.0002), .init(G.labelRadius, 0)],
            segments: 128
        ) { angle, radius, _ in
            SIMD2(0.5 + cos(angle) * radius / 0.1, 0.5 + sin(angle) * radius / 0.1)
        }
        let mesh = Mesh.resource([disc])
        label.model = ModelComponent(mesh: mesh, materials: [Look.label(TurntableTextures.plainLabel)])
        label.position.y = face
        label.name = "label"
        incomingLabel.model = ModelComponent(mesh: mesh, materials: [Look.label(TurntableTextures.plainLabel)])
        incomingLabel.position.y = face + 0.0001
        incomingLabel.isEnabled = false
        spinning.addChild(label)
        spinning.addChild(incomingLabel)

        add([Self.disc(0.0036, 0.0165, 0.0030, segments: 32)], [Look.chrome], to: spinning, at: [0, top, 0],
            name: "spindle")
    }

    private func buildTonearm() {
        let base = Entity()
        base.position = [G.pivot.x, G.deckY, G.pivot.y]
        addChild(base)
        add([Self.disc(0.0300, 0.0045, 0.0009, segments: 96)], [Look.turnedAluminium], to: base)
        add([Self.disc(0.0235, 0.0085, 0.0008, segments: 96)], [Look.blackMetal], to: base, at: [0, 0.0045, 0])
        add([Self.disc(0.0205, 0.0030, 0.0008, segments: 96)], [Look.turnedAluminium], to: base, at: [0, 0.0130, 0])

        armYaw.name = "tonearm"
        armYaw.position = [G.pivot.x, G.pivotY, G.pivot.y]
        addChild(armYaw)
        let floor = G.deckY + 0.016 - G.pivotY
        add([Self.disc(0.0185, 0.0050, 0.0010, segments: 96)], [Look.satinAluminium], to: armYaw, at: [0, floor, 0])
        for side in [-1, 1] as [Float] {
            let top: Float = 0.0066
            let cheek = add(
                Mesh.roundedBox([top - floor + 0.003, 0.0042, 0.0132], corner: 0.0065, bevel: 0.0009),
                [Look.satinAluminium, Look.satinAluminium, Look.satinAluminium], to: armYaw,
                at: [side * 0.0140, (top + floor - 0.003) / 2, 0])
            cheek.orientation = simd_quatf(angle: .pi / 2, axis: [0, 0, 1])
            let cap = add([Self.disc(0.0040, 0.0030, 0.0008, segments: 32)], [Look.chrome], to: armYaw,
                          at: [side * 0.0160, 0, 0])
            cap.orientation = simd_quatf(angle: -side * .pi / 2, axis: [0, 0, 1])
        }

        armYaw.addChild(armPitch)
        let along = simd_quatf(angle: .pi / 2, axis: [1, 0, 0])
        /// Turned part along the arm, from `z` towards the headshell.
        @discardableResult
        func barrel(_ mesh: TurntableMesh, _ material: any Material, z: Float) -> ModelEntity {
            let entity = add([mesh], [material], to: armPitch, at: [0, 0, z])
            entity.orientation = along
            return entity
        }
        func cylinder(_ radius: Float, _ length: Float, _ fillet: Float) -> TurntableMesh {
            .lathe([.init(0, length), .init(radius, length, fillet), .init(radius, 0, fillet), .init(0, 0)])
        }

        let axle = add([cylinder(0.0032, 0.0250, 0.0004)], [Look.chrome], to: armPitch, at: [0.0125, 0, 0])
        axle.orientation = simd_quatf(angle: .pi / 2, axis: [0, 0, 1])
        barrel(cylinder(0.0088, 0.0260, 0.0014), Look.satinAluminium, z: -0.0130)
        barrel(cylinder(0.0062, 0.0060, 0.0008), Look.chrome, z: 0.0120)
        barrel(cylinder(0.0042, 0.0560, 0.0010), Look.chrome, z: -0.0660)

        // Counterweight with grip rings and its force dial.
        var weight: [TurntableMesh.Corner] = [.init(0, 0.0240), .init(0.0165, 0.0240, 0.0012)]
        for i in 0..<4 {
            let y = 0.0100 - Float(i) * 0.0018
            weight += [.init(0.0165, y, 0.0002), .init(0.0158, y - 0.0004, 0.0002),
                       .init(0.0158, y - 0.0010, 0.0002), .init(0.0165, y - 0.0014, 0.0002)]
        }
        weight += [.init(0.0165, 0, 0.0012), .init(0, 0)]
        barrel(.lathe(weight, segments: 96), Look.turnedAluminium, z: -0.0585)
        var dial = Look.solid(.white, roughness: 0.45)
        dial.baseColor = .init(texture: Look.sampled(TurntableTextures.dial))
        let dialMesh = Mesh.lathe(
            [.init(0, 0.0060), .init(0.0140, 0.0060, 0.0006), .init(0.0140, 0)], segments: 96
        ) { angle, radius, distance in
            SIMD2(angle / (2 * .pi), radius > 0.0138 ? min(0.98, max(0.02, (distance - 0.0135) / 0.006)) : 0.98)
        }
        barrel(dialMesh, dial, z: -0.0345)

        buildArmTubeAndHead()
        buildArmRest()
    }

    private static let headDirection = SIMD3<Float>(
        -Float(sin(TurntableGeometry.headshellOffset)), 0, Float(cos(TurntableGeometry.headshellOffset)))
    private static let stylusLocal = SIMD3<Float>(
        0, TurntableGeometry.recordTopY - TurntableGeometry.pivotY, Float(TurntableGeometry.armLength))

    /// Centre line of the S shaped tube, in the arm's frame.
    private static let armPath: [SIMD3<Float>] = {
        let head = SIMD3<Float>(0, 0, stylusLocal.z) - headDirection * 0.040
        let a = SIMD3<Float>(0, 0, 0.012), b = SIMD3<Float>(0, 0, 0.052)
        let middle = SIMD3<Float>(0.0165, 0, 0.122)
        let slope = normalize(SIMD3<Float>(0.26, 0, 1))
        return [a, SIMD3(0, 0, 0.030), b]
            + Mesh.bezier(b, b + [0, 0, 0.026], middle - slope * 0.024, middle, steps: 24)
            + Mesh.bezier(middle, middle + slope * 0.045, head - headDirection * 0.046, head, steps: 36)
    }()

    private func buildArmTubeAndHead() {
        add([.tube(Self.armPath, radius: 0.0044, segments: 32)], [Look.tube], to: armPitch)

        let head = Entity()
        head.name = "headshell"
        head.position = [0, 0, Self.stylusLocal.z]
        head.orientation = simd_quatf(angle: -Float(G.headshellOffset), axis: [0, 1, 0])
        armPitch.addChild(head)

        // Locking collar.
        let collar = add(
            [.lathe([.init(0, 0.0100), .init(0.0062, 0.0100, 0.0008), .init(0.0062, 0.0062, 0.0003),
                     .init(0.0056, 0.0058, 0.0003), .init(0.0056, 0.0046, 0.0003), .init(0.0062, 0.0042, 0.0003),
                     .init(0.0062, 0, 0.0008), .init(0, 0)])],
            [Look.satinAluminium], to: head, at: [0, 0, -0.0430])
        collar.orientation = simd_quatf(angle: .pi / 2, axis: [1, 0, 0])
        let neck = add([Self.disc(0.0032, 0.0080, 0, segments: 32)], [Look.blackMetal], to: head, at: [0, 0, -0.0350])
        neck.orientation = simd_quatf(angle: .pi / 2, axis: [1, 0, 0])

        let shell: [any Material] = [Look.blackMetal, Look.blackMetal, Look.blackMetal]
        add(Mesh.roundedBox([0.0180, 0.0028, 0.0370], corner: 0.0040, bevel: 0.0007), shell, to: head,
            at: [0, 0.0006, -0.0125])
        add(Mesh.roundedBox([0.0125, 0.0040, 0.0120], corner: 0.0040, bevel: 0.0010), shell, to: head,
            at: [0, 0.0004, -0.0300])
        for side in [-1, 1] as [Float] {
            add([Self.disc(0.0016, 0.0011, 0.0004, segments: 24)], [Look.chrome], to: head,
                at: [side * 0.0060, 0.0020, -0.0070])
        }

        // Cartridge body, coloured stylus assembly, cantilever and tip.
        let body = Look.blackPlastic
        add(Mesh.roundedBox([0.0150, 0.0085, 0.0200], corner: 0.0012, bevel: 0.0007), [body, body, body], to: head,
            at: [0, -0.0050, -0.0075])
        var accent = Look.solid(Look.rgb(0.80, 0.50, 0.16), roughness: 0.3)
        accent.clearcoat = 0.4
        add(Mesh.roundedBox([0.0105, 0.0050, 0.0170], corner: 0.0014, bevel: 0.0008), [accent, accent, accent],
            to: head, at: [0, -0.0115, -0.0070])
        let tip = SIMD3<Float>(0, Self.stylusLocal.y, 0)
        add([.tube([[0, -0.0132, -0.0045], [0, -0.0158, -0.0020], tip + [0, 0.0012, 0.0003]],
                   radius: 0.0006, segments: 12)], [Look.satinAluminium], to: head)
        add([.lathe([.init(0, 0.0018), .init(0.0006, 0.0018), .init(0.00005, 0)], segments: 12)], [Look.chrome],
            to: head, at: tip)

        // Finger lift.
        let lift = [SIMD3<Float>(0.0070, 0.0010, -0.0060), SIMD3(0.0100, 0.0010, -0.0055)]
            + Mesh.bezier([0.0100, 0.0010, -0.0055], [0.0150, 0.0010, -0.0045], [0.0170, 0.0020, 0.0010],
                          [0.0180, 0.0060, 0.0050], steps: 14)
        add([.tube(lift, radius: 0.0008, segments: 14)], [Look.chrome], to: head)
    }

    private func buildArmRest() {
        let rest = TurntableLayout.armRest
        let reach = rest.y - G.pivot.y
        let pitch = Float(TurntableMotion.restLift * G.raisedPitch)
        let centre = G.pivotY - G.deckY + reach * sin(pitch)
        let x = Self.armPath.min { abs($0.z - reach) < abs($1.z - reach) }!.x
        let stand = Entity()
        stand.name = "armRest"
        stand.position = [G.pivot.x + x, G.deckY, rest.y]
        addChild(stand)
        add([Self.disc(0.0062, 0.0025, 0.0007, segments: 40)], [Look.satinAluminium], to: stand)
        add([Self.disc(0.0030, centre - 0.0060, 0, segments: 32)], [Look.satinAluminium], to: stand)
        let cradle: [SIMD3<Float>] = (0...20).map { step in
            let angle = Float.pi * (1 + Float(step) / 20)
            return [cos(angle) * 0.0062, centre + sin(angle) * 0.0062 - 0.0002, 0]
        }
        add([.tube(cradle, radius: 0.0016, segments: 16)], [Look.blackPlastic], to: stand)
    }

    private func buildControls() {
        let deck = G.deckY
        let button = Entity()
        button.name = "startButton"
        button.position = [TurntableLayout.button.x, deck, TurntableLayout.button.y]
        addChild(button)
        add([.lathe([.init(0.0140, 0.0004), .init(0.0143, 0.0016, 0.0002), .init(0.0168, 0.0016, 0.0006),
                     .init(0.0168, 0)], segments: 96)], [Look.blackMetal], to: button)
        add([.lathe([.init(0, 0.0034), .init(0.0105, 0.0036, 0.004), .init(0.0135, 0.0042, 0.0007),
                     .init(0.0135, 0)], segments: 96)], [Look.turnedAluminium], to: button)

        lamp.model = ModelComponent(
            mesh: Mesh.resource([Self.disc(0.0014, 0.0008, 0.0006, segments: 24)]),
            materials: [Look.lamp(isOn: false)])
        lamp.name = "lamp"
        lamp.position = [TurntableLayout.lamp.x, deck, TurntableLayout.lamp.y]
        addChild(lamp)
        add([.lathe([.init(0.0015, 0.0006), .init(0.0024, 0.0006, 0.0003), .init(0.0024, 0)], segments: 32)],
            [Look.chrome], to: self, at: lamp.position)

        // Adapter for large hole singles, parked at the back.
        add([.lathe([.init(0, 0.0045), .init(0.0036, 0.0045, 0.0003), .init(0.0044, 0.0072, 0.0005),
                     .init(0.0190, 0.0066, 0.0010), .init(0.0190, 0)], segments: 96)],
            [Look.turnedAluminium], to: self,
            at: [TurntableLayout.adapter.x, deck, TurntableLayout.adapter.y], name: "adapter")

        let lever = Entity()
        lever.position = [TurntableLayout.lever.x, deck, TurntableLayout.lever.y]
        addChild(lever)
        add([Self.disc(0.0050, 0.0110, 0.0009, segments: 40)], [Look.satinAluminium], to: lever)
        let handle = [SIMD3<Float>(0, 0.0080, 0)]
            + Mesh.bezier([0, 0.0080, 0], [0, 0.0080, 0.0100], [0, 0.0100, 0.0160], [0, 0.0145, 0.0260], steps: 12)
        add([.tube(handle, radius: 0.0013, segments: 16)], [Look.chrome], to: lever)
        add([.tube([[0, 0.0140, 0.0250], [0, 0.0168, 0.0312]], radius: 0.0023, segments: 20)],
            [Look.blackPlastic], to: lever)
    }
}
