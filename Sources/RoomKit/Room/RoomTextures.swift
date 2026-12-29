import AppKit
import CoreGraphics
import ImageIO
import Metal
import RealityKit

@MainActor
enum RoomTextures {
    private static var files: [String: TextureResource] = [:]

    /// Texture of the bundled surfaces ("floor", "wall", "walnut").
    static func file(_ name: String, _ semantic: TextureResource.Semantic) -> TextureResource? {
        if let texture = files[name] { return texture }
        let url = RoomKitResources.directory.appendingPathComponent("textures/\(name).jpg")
        do {
            let texture = try TextureResource.load(
                contentsOf: url, options: .init(semantic: semantic, mipmapsMode: .allocateAndGenerateAll))
            files[name] = texture
            return texture
        } catch {
            RoomAssets.log.error("Cannot load the texture \(name, privacy: .public)")
            return nil
        }
    }

    /// The bundled wall is dark and stained: only its relief is kept, on a cream paint.
    static let plaster: TextureResource? = {
        let url = RoomKitResources.directory.appendingPathComponent("textures/wall_diffuse.jpg")
        guard let image = decode(CGImageSourceCreateWithURL(url as CFURL, nil), longestSide: 1024) else { return nil }
        let context = Raster.context(width: image.width, height: image.height)
        // Slightly larger: the outer pixels of a reduced image are darker and would draw a seam.
        context.draw(
            image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height).insetBy(dx: -2, dy: -2))
        guard let data = context.data else { return nil }
        let stride = context.bytesPerRow, height = image.height, width = image.width
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        var mean: Float = 0
        for y in 0..<height { for x in 0..<width { mean += Float(bytes[y * stride + x * 4 + 1]) } }
        mean /= Float(width * height)
        let cream = SIMD3<Float>(0.905, 0.855, 0.765) * 255
        for y in 0..<height {
            for x in 0..<width {
                let pixel = bytes + y * stride + x * 4
                let color = cream * (1 + (Float(pixel[1]) / mean - 1) * 0.35)
                for i in 0..<3 { pixel[i] = UInt8(min(255, max(0, color[i]))) }
            }
        }
        return context.makeImage().flatMap { texture($0, .color) }
    }()

    static func texture(_ image: CGImage, _ semantic: TextureResource.Semantic) -> TextureResource? {
        try? TextureResource(image: image, options: .init(semantic: semantic, mipmapsMode: .allocateAndGenerateAll))
    }

    /// Without it, the first row of a fade blends with the last one.
    static func clamped(_ texture: TextureResource) -> MaterialParameters.Texture {
        let descriptor = MTLSamplerDescriptor()
        (descriptor.sAddressMode, descriptor.tAddressMode) = (.clampToEdge, .clampToEdge)
        (descriptor.minFilter, descriptor.magFilter, descriptor.mipFilter) = (.linear, .linear, .linear)
        return .init(texture, sampler: .init(descriptor))
    }

    static func gray(
        width: Int, height: Int, _ value: @Sendable (_ u: Float, _ v: Float) -> Float
    ) -> TextureResource {
        let image = Raster.image(width: width, height: height) { x, y, pixel in
            pixel.gray(value((Float(x) + 0.5) / Float(width), (Float(y) + 0.5) / Float(height)))
        }
        guard let texture = texture(image, .raw) else { preconditionFailure("Cannot create a texture") }
        return texture
    }

    /// Crops to `aspect` (width over height) around the centre, and limits the size.
    static func filling(_ image: CGImage, aspect: Float, longestSide: Int = 1024) -> CGImage? {
        guard aspect.isFinite, aspect > 0, image.width > 0, image.height > 0 else { return nil }
        let source = CGSize(width: image.width, height: image.height)
        let ratio = CGFloat(aspect)
        let crop = source.width / source.height > ratio
            ? CGSize(width: source.height * ratio, height: source.height)
            : CGSize(width: source.width, height: source.width / ratio)
        let scale = min(1, CGFloat(longestSide) / max(crop.width, crop.height))
        let width = max(1, Int((crop.width * scale).rounded())), height = max(1, Int((crop.height * scale).rounded()))
        let context = Raster.context(width: width, height: height)
        context.interpolationQuality = .high
        let drawn = CGSize(
            width: source.width * CGFloat(width) / crop.width, height: source.height * CGFloat(height) / crop.height)
        context.draw(
            image,
            in: CGRect(
                x: (CGFloat(width) - drawn.width) / 2, y: (CGFloat(height) - drawn.height) / 2,
                width: drawn.width, height: drawn.height))
        return context.makeImage()
    }

    /// Reads an image upright, no larger than needed. `nil` when the file is missing or is not an image.
    nonisolated static func decode(_ source: CGImageSource?, longestSide: Int) -> CGImage? {
        guard let source else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(
            source, 0,
            [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: longestSide,
                kCGImageSourceShouldCacheImmediately: true,
            ] as CFDictionary)
    }

    /// Print shown in the frames until a photo is chosen: a low sun over three hills.
    static func print(aspect: Float) -> CGImage {
        let width = aspect < 1 ? Int(1024 * aspect) : 1024, height = aspect < 1 ? 1024 : Int(1024 / aspect)
        let context = Raster.context(width: max(width, 1), height: max(height, 1))
        let (w, h) = (CGFloat(width), CGFloat(height)), unit = min(w, h)
        func fill(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) {
            context.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: 1))
        }
        fill(0.90, 0.85, 0.75)
        context.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let area = CGRect(x: 0, y: 0, width: w, height: h).insetBy(dx: unit * 0.11, dy: unit * 0.11)
        context.clip(to: area)
        fill(0.87, 0.72, 0.48)
        context.fill(area)
        let sun = CGPoint(x: area.midX, y: area.minY + area.height * 0.52)
        for (radius, color) in [
            (0.40, (0.84, 0.60, 0.32)), (0.31, (0.79, 0.46, 0.23)), (0.22, (0.69, 0.32, 0.17)),
        ] as [(CGFloat, (CGFloat, CGFloat, CGFloat))] {
            fill(color.0, color.1, color.2)
            let r = radius * unit
            context.fillEllipse(in: CGRect(x: sun.x - r, y: sun.y - r, width: 2 * r, height: 2 * r))
        }
        for (level, bend, color) in [
            (0.46, 0.10, (0.52, 0.44, 0.27)), (0.32, -0.12, (0.33, 0.32, 0.21)), (0.17, 0.08, (0.22, 0.17, 0.13)),
        ] as [(CGFloat, CGFloat, (CGFloat, CGFloat, CGFloat))] {
            fill(color.0, color.1, color.2)
            let y = area.minY + area.height * level
            context.move(to: CGPoint(x: area.minX, y: area.minY))
            context.addLine(to: CGPoint(x: area.minX, y: y))
            context.addCurve(
                to: CGPoint(x: area.maxX, y: y - bend * unit * 0.4),
                control1: CGPoint(x: area.minX + area.width * 0.35, y: y + bend * unit * 1.6),
                control2: CGPoint(x: area.minX + area.width * 0.65, y: y - bend * unit * 1.6))
            context.addLine(to: CGPoint(x: area.maxX, y: area.minY))
            context.fillPath()
        }
        return context.makeImage()!
    }
}
