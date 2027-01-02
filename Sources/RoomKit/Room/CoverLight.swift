import CoreGraphics
import simd

/// The light a cover gives to the lamps. Colours are linear, red first.
enum CoverLight {
    static let luminance = SIMD3<Float>(0.2126, 0.7152, 0.0722)

    /// The main vivid colour of a cover, with a little white left in it; `nil` for a grey or black and white cover.
    static func color(of image: CGImage) -> SIMD3<Float>? {
        let side = 48, hues = 24
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))

        var weights = [Float](repeating: 0, count: hues)
        var sums = [SIMD3<Float>](repeating: .zero, count: hues)
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let c = SIMD3(Float(pixels[i]), Float(pixels[i + 1]), Float(pixels[i + 2])) / 255
            let high = c.max(), chroma = high - c.min()
            // Compressed greys always have a little colour.
            guard chroma > 0.12 else { continue }
            let saturation = chroma / high
            let weight = chroma * saturation
            let bin = min(hues - 1, Int(hue(c, high, chroma) * Float(hues)))
            weights[bin] += weight
            sums[bin] += c * weight
        }
        func around(_ i: Int) -> [Int] { [(i + hues - 1) % hues, i, (i + 1) % hues] }
        let scores = (0..<hues).map { i in around(i).reduce(0) { $0 + weights[$1] } }
        guard let best = scores.indices.max(by: { scores[$0] < scores[$1] }),
            scores[best] > 0.008 * Float(side * side)
        else { return nil }
        let mean = around(best).reduce(SIMD3<Float>.zero) { $0 + sums[$1] } / scores[best]
        // Full brightness: only the hue and how pure it is matter for a light. A wall washes colours out, hence the power.
        let full = linear(mean / mean.max())
        let pure = SIMD3<Float>(pow(full.x, 1.5), pow(full.y, 1.5), pow(full.z, 1.5))
        return pure * 0.94 + 0.06
    }

    private static func hue(_ c: SIMD3<Float>, _ high: Float, _ chroma: Float) -> Float {
        let sixth: Float = if high == c.x {
            (c.y - c.z) / chroma
        } else if high == c.y {
            (c.z - c.x) / chroma + 2
        } else {
            (c.x - c.y) / chroma + 4
        }
        let turn = sixth / 6
        return turn < 0 ? turn + 1 : turn
    }

    static func linear(_ c: SIMD3<Float>) -> SIMD3<Float> {
        func one(_ v: Float) -> Float { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return [one(c.x), one(c.y), one(c.z)]
    }

    static func encoded(_ c: SIMD3<Float>) -> SIMD3<Float> {
        func one(_ v: Float) -> Float { v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055 }
        return [one(c.x), one(c.y), one(c.z)]
    }
}

/// The colour of the lamps: their own, or the one of the cover. It changes slowly.
struct LampColor {
    static let duration = 1.6

    private let own: SIMD3<Float>
    private var from: SIMD3<Float>
    private var target: SIMD3<Float>
    private var progress = 1.0

    /// `own` is the linear colour of the bulbs without a cover.
    init(own: SIMD3<Float>) {
        self.own = own
        from = own
        target = own
    }

    var isChanging: Bool { progress < 1 }

    /// As bright as the bulbs' own colour, so that a change of record never dims the room.
    var value: SIMD3<Float> {
        guard isChanging else { return target }
        let t = Float(progress * progress * (3 - 2 * progress))
        return from + (target - from) * t
    }

    /// Returns false when the colour stays the same.
    mutating func show(_ cover: SIMD3<Float>?, atOnce: Bool) -> Bool {
        let wanted = cover.map { $0 * (dot(own, CoverLight.luminance) / dot($0, CoverLight.luminance)) } ?? own
        guard wanted != target else { return false }
        from = value
        target = wanted
        progress = atOnce ? 1 : 0
        return true
    }

    mutating func advance(by dt: Double) { progress = min(1, progress + dt / Self.duration) }

    mutating func finish() { progress = 1 }
}
