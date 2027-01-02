import AppKit
import Metal
import RealityKit

@MainActor
enum TurntableMaterials {
    /// Radial maps are stretched along u: anisotropic filtering would undersample them and draw moiré.
    static func sampled(_ resource: TextureResource, maxAnisotropy: Int = 16) -> MaterialParameters.Texture {
        let descriptor = MTLSamplerDescriptor()
        descriptor.sAddressMode = .repeat
        descriptor.tAddressMode = .repeat
        descriptor.minFilter = .linear
        descriptor.magFilter = .linear
        descriptor.mipFilter = .linear
        descriptor.maxAnisotropy = maxAnisotropy
        return MaterialParameters.Texture(resource, sampler: .init(descriptor))
    }

    static func metal(
        _ color: NSColor, roughness: Float, anisotropy: Float = 0, turned: Bool = false
    ) -> PhysicallyBasedMaterial {
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: color)
        material.metallic = 1.0
        material.roughness = .init(floatLiteral: roughness)
        material.anisotropyLevel = .init(floatLiteral: anisotropy)
        if turned {
            material.normal = .init(texture: sampled(TurntableTextures.turnedNormal, maxAnisotropy: 1))
        }
        return material
    }

    static func solid(_ color: NSColor, roughness: Float) -> PhysicallyBasedMaterial {
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: color)
        material.metallic = 0.0
        material.roughness = .init(floatLiteral: roughness)
        return material
    }

    static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> NSColor {
        NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
    }

    static let turnedAluminium = metal(rgb(0.90, 0.90, 0.90), roughness: 0.30, anisotropy: 0.7, turned: true)
    static let satinAluminium = metal(rgb(0.86, 0.86, 0.87), roughness: 0.32)
    static let chrome = metal(rgb(0.93, 0.93, 0.94), roughness: 0.06)
    static let tube: PhysicallyBasedMaterial = {
        var material = chrome
        material.baseColor = .init(texture: sampled(TurntableTextures.tubeReflection, maxAnisotropy: 1))
        return material
    }()
    static let blackMetal = metal(rgb(0.13, 0.13, 0.135), roughness: 0.38)
    static let blackPlastic = solid(rgb(0.045, 0.045, 0.05), roughness: 0.42)
    static let rubber = solid(rgb(0.05, 0.05, 0.05), roughness: 0.85)
    static let felt = solid(rgb(0.07, 0.07, 0.07), roughness: 1)

    static let paleDeck = solid(rgb(0.80, 0.765, 0.70), roughness: 0.34)

    static let walnut: PhysicallyBasedMaterial = {
        let maps = TurntableTextures.walnut
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(texture: sampled(maps.color))
        material.metallic = 0.0
        material.roughness = .init(texture: sampled(maps.roughness))
        material.normal = .init(texture: sampled(maps.normal))
        return material
    }()

    static let vinyl: PhysicallyBasedMaterial = {
        let maps = TurntableTextures.vinyl
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: rgb(0.035, 0.035, 0.038))
        material.metallic = 0.0
        material.specular = 0.55
        material.roughness = .init(texture: sampled(maps.roughness, maxAnisotropy: 1))
        material.normal = .init(texture: sampled(maps.normal, maxAnisotropy: 1))
        material.anisotropyLevel = 0.85
        return material
    }()

    static let deckShadow: UnlitMaterial = {
        var material = UnlitMaterial(color: .black)
        material.blending = .transparent(
            opacity: .init(scale: 1, texture: .init(TurntableTextures.deckShadow)))
        return material
    }()

    static func label(_ texture: TextureResource) -> PhysicallyBasedMaterial {
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(texture: sampled(texture))
        material.metallic = 0.0
        material.roughness = 0.55
        material.specular = 0.4
        return material
    }

    static func sleevePrint(_ texture: TextureResource) -> PhysicallyBasedMaterial {
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(texture: sampled(texture))
        material.normal = .init(texture: sampled(TurntableTextures.sleeveNormal))
        material.metallic = 0.0
        material.roughness = 0.42
        return material
    }

    static func lamp(isOn: Bool) -> PhysicallyBasedMaterial {
        var material = solid(isOn ? rgb(1, 0.62, 0.25) : rgb(0.22, 0.12, 0.06), roughness: 0.25)
        material.emissiveColor = .init(color: rgb(1, 0.50, 0.16))
        material.emissiveIntensity = isOn ? 0.8 : 0
        return material
    }
}
