import AppKit
import CoreGraphics
import Foundation
import RealityKit

/// Every texture is computed once per process and shared between entities.
@MainActor
enum TurntableTextures {
    /// The walnut image covers this many metres and repeats along the grain.
    static let walnutSize = SIMD2<Float>(0.5, 0.45)

    static let walnut: (color: TextureResource, roughness: TextureResource, normal: TextureResource) = {
        let (width, height) = (2048, 2048)
        let field = Raster.scalar(width: width, height: height, channels: 2) { x, y, out in
            let u = Float(x) / Float(width), v = Float(y) / Float(height)
            // Flat sawn board: growth rings cut at a shallow, wandering angle.
            let depth = 0.030 + 0.075 * Noise.value(u, v * 0.6, 3, 1, seed: 1)
                + 0.010 * Noise.value(u, v, 9, 3, seed: 2)
            let across = (v - 0.46) * 0.45 + 0.012 * (Noise.value(u, v, 5, 2, seed: 3) - 0.5)
            let rings = (across * across + depth * depth).squareRoot() / 0.0085
                + 0.16 * Noise.value(u, v, 14, 90, seed: 4)
            let phase = rings - rings.rounded(.down)
            let late = phase * phase * phase * (1 - Noise.smooth(0.93, 1, phase))
            let ringShade = 0.55 + 0.45 * Noise.value(rings.rounded(.down) * 0.37, 0.5, 64, 1, seed: 5)
            let fibre = Noise.value(u, v, 36, 700, seed: 6)
            let streak = Noise.value(u, v, 5, 60, seed: 7)
            let cloud = Noise.value(u, v, 4, 5, seed: 8)
            // Pores: thin dashes along the grain, denser in the late wood, slightly off axis.
            let drift = v + 0.0016 * Noise.value(u, v, 40, 30, seed: 10)
            let dash = Noise.value(u, drift, 90, 1000, seed: 9) * (0.6 + 0.4 * Noise.value(u, drift, 230, 900, seed: 11))
            let pore = Noise.smooth(0.56, 0.86, dash) * (0.35 + 0.65 * phase)
            out[0] = 0.50 * late * ringShade + 0.20 * fibre + 0.24 * streak + 0.22 * cloud
            out[1] = pore
        }
        let color = Raster.image(width: width, height: height) { x, y, out in
            let i = (y * width + x) * 2
            let tone = min(1, max(0, field[i] * 1.1 - 0.02))
            let pore = 1 - 0.36 * field[i + 1]
            let light = SIMD3<Float>(0.530, 0.345, 0.215), dark = SIMD3<Float>(0.205, 0.115, 0.070)
            out.rgb((light + (dark - light) * tone) * pore)
        }
        let roughness = Raster.image(width: width, height: height) { x, y, out in
            let i = (y * width + x) * 2
            out.gray(0.36 + 0.12 * field[i] + 0.20 * field[i + 1])
        }
        let normal = Raster.normal(width: width, height: height, strength: 0.30) { x, y in
            let i = (y * width + x) * 2
            return -field[i + 1] - 0.25 * field[i]
        }
        return (
            texture(color, .color), texture(roughness, .raw), texture(normal, .normal)
        )
    }()

    /// Radial maps for the playing side: v runs from the label (0) to the outer edge (1).
    static let vinyl: (roughness: TextureResource, normal: TextureResource) = {
        let height = 4096
        let gaps: [Float] = [0.1262, 0.1105, 0.0921, 0.0764]

        /// 1 inside the recorded area, 0 in the lead-in, between tracks and in the run-out.
        @Sendable func recorded(_ r: Float) -> Float {
            var level = Noise.smooth(0.0594, 0.0598, r) * (1 - Noise.smooth(0.1458, 0.1462, r))
            for gap in gaps { level *= Noise.smooth(0.0003, 0.0006, abs(r - gap)) }
            return level
        }
        // Row 0 is the top of the image, hence the outer edge.
        @Sendable func radiusAt(_ y: Int) -> Float { 0.150 - 0.100 * (Float(y) + 0.5) / Float(height) }

        let roughness = Raster.image(width: 256, height: height / 2) { x, y, out in
            let r = radiusAt(y * 2), a = Float(x) / 256
            let level = recorded(r)
            let position = (r - 0.05) / 0.1
            let loudness = 0.55 * Noise.value(0.5, position, 1, 55, seed: 21)
                + 0.45 * Noise.value(a, position, 7, 420, seed: 22)
            out.gray(0.17 + level * (0.13 + 0.17 * loudness))
        }
        let normal = Raster.image(width: 4, height: height) { _, y, out in
            let r = radiusAt(y)
            let level = recorded(r)
            let position = (r - 0.05) / 0.1
            let swell = 0.5 + 0.8 * Noise.value(0.5, position, 1, 300, seed: 23)
            // Real grooves are about 0.1 mm apart; 0.2 mm survives the texture resolution.
            var slope = sin(2 * .pi * r / 0.0002) * 0.13 * swell * level
            // The single coarse groove visible between tracks and in the run-out.
            slope += sin(2 * .pi * r / 0.0011) * 0.10 * (1 - level)
            let n = SIMD3<Float>(0, slope, 1)
            let unit = n / (n * n).sum().squareRoot()
            out.rgb(unit * 0.5 + 0.5)
        }
        return (texture(roughness, .raw), texture(normal, .normal))
    }()

    /// Fine circular tool marks for turned aluminium: v in radius or distance.
    static let turnedNormal: TextureResource = {
        let height = 1024
        let image = Raster.image(width: 4, height: height) { _, y, out in
            let v = Float(y) / Float(height)
            let slope = (Noise.value(0.5, v, 1, 380, seed: 31) - 0.5) * 0.12
            let n = SIMD3<Float>(0, slope, 1)
            out.rgb(n / (n * n).sum().squareRoot() * 0.5 + 0.5)
        }
        return texture(image, .normal)
    }()

    /// The tube mirrors the dark record from below: a probe cannot know that, so it is painted in.
    static let tubeReflection: TextureResource = {
        let image = Raster.image(width: 4, height: 256) { _, y, out in
            let angle = 2 * Float.pi * (1 - (Float(y) + 0.5) / 256)
            let level = Noise.smooth(0.02, 0.34, sin(angle))
            let edge = 0.10 * exp(-pow((sin(angle) + 0.55) / 0.18, 2))
            out.rgb(SIMD3(0.27, 0.26, 0.25) + SIMD3(0.67, 0.68, 0.69) * level + edge)
        }
        return texture(image, .color)
    }()

    /// Soft contact shadows on the deck, as an opacity map covering the whole plinth.
    static let deckShadow: TextureResource = {
        let size = TurntableGeometry.plinthSize
        let scale: CGFloat = 2600
        let (width, height) = (Int(CGFloat(size.x) * scale), Int(CGFloat(size.z) * scale))
        let context = Raster.context(width: width, height: height)
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        func blob(_ center: SIMD2<Float>, _ radius: Float, blur: CGFloat, _ opacity: CGFloat) {
            let x = (CGFloat(center.x) + CGFloat(size.x) / 2) * scale
            let y = (CGFloat(size.z) / 2 - CGFloat(center.y)) * scale
            let r = CGFloat(radius) * scale
            // Draw only the blurred shadow: the shape itself stays outside the image.
            let away = CGFloat(width) * 3
            context.saveGState()
            context.setBlendMode(.screen)
            context.setShadow(
                offset: CGSize(width: away, height: 0), blur: blur * scale,
                color: CGColor(gray: opacity, alpha: 1))
            context.fillEllipse(in: CGRect(x: x - r - away, y: y - r, width: 2 * r, height: 2 * r))
            context.restoreGState()
        }
        let g = TurntableGeometry.self
        blob(g.spindle, g.platterRadius - 0.001, blur: 0.022, 0.62)
        blob(g.spindle, g.platterRadius, blur: 0.005, 0.45)
        for part in [(g.pivot, Float(0.031)), (TurntableLayout.button, 0.017), (TurntableLayout.adapter, 0.0195),
                     (TurntableLayout.lever, 0.0055)] {
            blob(part.0, part.1, blur: 0.010, 0.45)
            blob(part.0, part.1, blur: 0.002, 0.40)
        }
        blob(TurntableLayout.armRest, 0.0065, blur: 0.006, 0.5)
        return texture(context.makeImage()!, .raw)
    }()

    /// White ticks on black, for the tracking force dial.
    static let dial: TextureResource = {
        let context = Raster.context(width: 1024, height: 64)
        context.setFillColor(gray: 0.03, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 1024, height: 64))
        context.setFillColor(gray: 0.85, alpha: 1)
        for i in 0..<40 {
            let tall = i % 5 == 0
            context.fill(CGRect(x: CGFloat(i) * 25.6 + 6, y: 0, width: tall ? 6 : 4, height: tall ? 44 : 26))
        }
        return texture(context.makeImage()!, .color)
    }()

    // MARK: Artwork

    /// Square crop, resized. `nil` when the image cannot be uploaded.
    static func artwork(_ image: CGImage, side: Int) -> TextureResource? {
        guard image.width > 0, image.height > 0 else { return nil }
        let side = min(side, max(256, min(image.width, image.height)))
        let context = Raster.context(width: side, height: side)
        context.interpolationQuality = .high
        context.setFillColor(gray: 0.9, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        let scale = CGFloat(side) / CGFloat(min(image.width, image.height))
        let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        context.draw(
            image,
            in: CGRect(
                x: (CGFloat(side) - size.width) / 2, y: (CGFloat(side) - size.height) / 2,
                width: size.width, height: size.height))
        return context.makeImage().flatMap { try? TextureResource(image: $0, options: .init(semantic: .color)) }
    }

    /// Two tone paper label with thin printed rules, no text.
    static let plainLabel = texture(plainLabelImage, .color)

    static let plainLabelImage: CGImage = {
        let side: CGFloat = 1024
        let context = Raster.context(width: Int(side), height: Int(side))
        let paper = CGColor(srgbRed: 0.87, green: 0.82, blue: 0.72, alpha: 1)
        let ink = CGColor(srgbRed: 0.62, green: 0.27, blue: 0.17, alpha: 1)
        context.setFillColor(paper)
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        context.setFillColor(ink)
        context.fill(CGRect(x: 0, y: side * 0.60, width: side, height: side * 0.40))
        context.fill(CGRect(x: 0, y: side * 0.580, width: side, height: side * 0.006))
        context.setStrokeColor(paper)
        context.setLineWidth(3)
        context.strokeEllipse(in: CGRect(x: 0, y: 0, width: side, height: side).insetBy(dx: 34, dy: 34))
        context.setStrokeColor(ink)
        context.saveGState()
        context.clip(to: CGRect(x: 0, y: 0, width: side, height: side * 0.575))
        context.strokeEllipse(in: CGRect(x: 0, y: 0, width: side, height: side).insetBy(dx: 34, dy: 34))
        context.restoreGState()
        for (i, width) in [0.30, 0.22, 0.26].enumerated() {
            context.fill(CGRect(
                x: side * (0.5 - width / 2), y: side * (0.30 - 0.035 * CGFloat(i)), width: side * width, height: 5))
        }
        return context.makeImage()!
    }()

    static func placeholder(symbol: String) -> TextureResource {
        texture(placeholderImage(symbol: symbol), .color)
    }

    static func placeholderImage(symbol: String) -> CGImage {
        let side: CGFloat = 1024
        let context = Raster.context(width: Int(side), height: Int(side))
        context.setFillColor(CGColor(srgbRed: 0.72, green: 0.69, blue: 0.64, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        let tint = NSColor(srgbRed: 0.45, green: 0.42, blue: 0.38, alpha: 1)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        let configuration = NSImage.SymbolConfiguration(pointSize: 300, weight: .light)
            .applying(.init(paletteColors: [tint]))
        if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration) {
            let scale = min(1, 420 / max(image.size.width, image.size.height))
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            image.draw(in: CGRect(
                x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
        } else {
            let text = NSAttributedString(
                string: symbol,
                attributes: [.font: NSFont.systemFont(ofSize: 420, weight: .light), .foregroundColor: tint])
            let size = text.size()
            text.draw(at: CGPoint(x: (side - size.width) / 2, y: (side - size.height) / 2))
        }
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()!
    }

    /// Printed card: slight waviness, fibres and the ring that a record wears into its sleeve.
    static let sleeveNormal: TextureResource = {
        let side = 768
        let image = Raster.normal(width: side, height: side, strength: 1) { x, y in
            let u = Float(x) / Float(side), v = Float(y) / Float(side)
            let r = ((u - 0.5) * (u - 0.5) + (v - 0.5) * (v - 0.5)).squareRoot()
            let ring = exp(-pow((r - 0.462) / 0.010, 2)) * 0.22
            return 5 * Noise.value(u, v, 3, 3, seed: 41) + 0.035 * Noise.value(u, v, 340, 340, seed: 42) + ring
        }
        return texture(image, .normal)
    }()

    private static func texture(_ image: CGImage, _ semantic: TextureResource.Semantic) -> TextureResource {
        do {
            return try TextureResource(image: image, options: .init(semantic: semantic))
        } catch {
            preconditionFailure("Cannot create a procedural texture: \(error)")
        }
    }
}

/// Value noise, periodic over 0..1 in both directions.
enum Noise {
    static func smooth(_ a: Float, _ b: Float, _ x: Float) -> Float {
        let t = min(1, max(0, (x - a) / (b - a)))
        return t * t * (3 - 2 * t)
    }

    static func value(_ u: Float, _ v: Float, _ columns: Int32, _ rows: Int32, seed: UInt32) -> Float {
        let x = u * Float(columns), y = v * Float(rows)
        let fx = x.rounded(.down), fy = y.rounded(.down)
        let tx = x - fx, ty = y - fy
        let sx = tx * tx * (3 - 2 * tx), sy = ty * ty * (3 - 2 * ty)
        let x0 = wrap(Int32(fx), columns), x1 = wrap(Int32(fx) &+ 1, columns)
        let y0 = wrap(Int32(fy), rows), y1 = wrap(Int32(fy) &+ 1, rows)
        let top = hash(x0, y0, seed) * (1 - sx) + hash(x1, y0, seed) * sx
        let bottom = hash(x0, y1, seed) * (1 - sx) + hash(x1, y1, seed) * sx
        return top * (1 - sy) + bottom * sy
    }

    private static func wrap(_ i: Int32, _ n: Int32) -> Int32 {
        let r = i % n
        return r < 0 ? r + n : r
    }

    private static func hash(_ x: Int32, _ y: Int32, _ seed: UInt32) -> Float {
        var h = UInt32(bitPattern: x) &* 374_761_393 &+ UInt32(bitPattern: y) &* 668_265_263 &+ seed &* 2_246_822_519
        h = (h ^ (h >> 13)) &* 1_274_126_177
        h ^= h >> 16
        return Float(h & 0xFFFFFF) / Float(0xFFFFFF)
    }
}

/// Pixel by pixel images, computed on every core.
enum Raster {
    struct Pixel {
        fileprivate let bytes: UnsafeMutablePointer<UInt8>

        func rgb(_ c: SIMD3<Float>) {
            for i in 0..<3 { bytes[i] = UInt8(min(1, max(0, c[i])) * 255 + 0.5) }
            bytes[3] = 255
        }

        func gray(_ value: Float) { rgb(SIMD3(repeating: value)) }
    }

    private struct Shared<T>: @unchecked Sendable {
        let base: UnsafeMutablePointer<T>
    }

    static func scalar(
        width: Int, height: Int, channels: Int,
        _ body: @Sendable (Int, Int, UnsafeMutablePointer<Float>) -> Void
    ) -> [Float] {
        var values = [Float](repeating: 0, count: width * height * channels)
        values.withUnsafeMutableBufferPointer { buffer in
            let shared = Shared(base: buffer.baseAddress!)
            DispatchQueue.concurrentPerform(iterations: height) { y in
                for x in 0..<width { body(x, y, shared.base + (y * width + x) * channels) }
            }
        }
        return values
    }

    static func image(width: Int, height: Int, _ body: @Sendable (Int, Int, Pixel) -> Void) -> CGImage {
        let context = context(width: width, height: height)
        let shared = Shared(base: context.data!.assumingMemoryBound(to: UInt8.self))
        let rowBytes = context.bytesPerRow
        DispatchQueue.concurrentPerform(iterations: height) { y in
            for x in 0..<width { body(x, y, Pixel(bytes: shared.base + y * rowBytes + x * 4)) }
        }
        return context.makeImage()!
    }

    /// Tangent space normals from a tiling height field, with +Y towards the top of the image.
    static func normal(
        width: Int, height: Int, strength: Float, _ elevation: @Sendable (Int, Int) -> Float
    ) -> CGImage {
        let field = scalar(width: width, height: height, channels: 1) { x, y, out in out[0] = elevation(x, y) }
        return image(width: width, height: height) { x, y, out in
            let left = field[y * width + (x + width - 1) % width], right = field[y * width + (x + 1) % width]
            let up = field[((y + height - 1) % height) * width + x], down = field[((y + 1) % height) * width + x]
            let n = SIMD3<Float>((left - right) * strength, (down - up) * strength, 2)
            out.rgb(n / (n * n).sum().squareRoot() * 0.5 + 0.5)
        }
    }

    static func context(width: Int, height: Int) -> CGContext {
        CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    }
}
