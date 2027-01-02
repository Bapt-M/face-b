import CoreGraphics
import FaceBCore
import Testing
import simd
@testable import RoomKit

@Suite struct CoverLightTests {
    /// Horizontal bands, from sRGB colours and their share of the height.
    private func cover(_ bands: [(SIMD3<Double>, Double)]) -> CGImage {
        let side = 100.0
        let context = CGContext(
            data: nil, width: 100, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        var y = 0.0
        for (c, share) in bands {
            context.setFillColor(CGColor(srgbRed: c.x, green: c.y, blue: c.z, alpha: 1))
            context.fill(CGRect(x: 0, y: y, width: side, height: share * side))
            y += share * side
        }
        return context.makeImage()!
    }

    @Test func vividColorWinsOverBlackAndWhite() throws {
        let c = try #require(CoverLight.color(of: cover([([0, 0, 0], 0.6), ([1, 1, 1], 0.25), ([0.1, 0.2, 0.9], 0.15)])))
        #expect(c.z > 2 * c.x && c.z > 2 * c.y)
        #expect(c.min() > 0.05, "some white is left")
    }

    @Test func darkCoversStillGiveTheirHue() throws {
        let c = try #require(CoverLight.color(of: cover([([0.35, 0.02, 0.05], 1)])))
        #expect(c.x > 4 * c.y && c.x > 4 * c.z)
    }

    @Test func redsOnBothSidesOfTheCircleAddUp() throws {
        let c = try #require(CoverLight.color(of: cover([
            ([0.9, 0.05, 0.12], 0.3), ([0.9, 0.12, 0.05], 0.3), ([0.1, 0.8, 0.1], 0.4),
        ])))
        #expect(c.x > 2 * c.y)
    }

    @Test func greyCoversGiveNone() {
        #expect(CoverLight.color(of: cover([([0, 0, 0], 0.5), ([0.95, 0.95, 0.93], 0.5)])) == nil)
        #expect(CoverLight.color(of: cover([([0.5, 0.5, 0.5], 1)])) == nil)
    }

    @Test func lampKeepsItsBrightnessAndChangesSlowly() {
        let own = SIMD3<Float>(1, 0.56, 0.24)
        func light(_ c: SIMD3<Float>) -> Float { dot(c, CoverLight.luminance) }
        var lamp = LampColor(own: own)
        let unchanged = !lamp.show(nil, atOnce: false), changed = lamp.show([0.12, 0.2, 1], atOnce: false)
        #expect(unchanged && changed)
        #expect(length(lamp.value - own) < 0.001 && lamp.isChanging)
        for _ in 0..<4 {
            lamp.advance(by: LampColor.duration / 4)
            #expect(abs(light(lamp.value) - light(own)) < 0.001)
        }
        #expect(!lamp.isChanging && lamp.value.z > lamp.value.x)
        _ = lamp.show(nil, atOnce: true)
        #expect(lamp.value == own)
    }

    @Test func everyDecorKeepsItsChoice() {
        var settings = AppSettings()
        #expect(!settings.lampFollowsCover)
        settings.use(.desk)
        #expect(settings.lampFollowsCover)
        settings.lampFollowsCover = false
        settings.use(.salon)
        #expect(!settings.lampFollowsCover)
        settings.use(.desk)
        #expect(!settings.lampFollowsCover)
    }
}
