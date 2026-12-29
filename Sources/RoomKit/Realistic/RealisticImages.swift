import CoreGraphics
import Foundation
import ImageIO
import Metal

/// Decodes linear images and uploads them.
struct RealisticImages: Sendable {
    /// A part of an image. `origin` is in pixels from the top left of the full one.
    struct Patch: @unchecked Sendable {
        var texture: any MTLTexture
        var origin: SIMD2<Float>
    }

    let device: any MTLDevice

    /// Full images are packed in 4 bytes per pixel: they hold no negative values.
    func full(_ url: URL) -> (any MTLTexture)? {
        guard let image = url.pathExtension == "heic" ? Self.logarithmic(url) : Self.pixels(url) else { return nil }
        var packed = [UInt32](repeating: 0, count: image.width * image.height)
        packed.withUnsafeMutableBufferPointer { out in
            image.data.withUnsafeBufferPointer { values in
                for i in 0..<out.count {
                    out[i] = Self.small(values[i * 4], bits: 6) | Self.small(values[i * 4 + 1], bits: 6) << 11
                        | Self.small(values[i * 4 + 2], bits: 5) << 22
                }
            }
        }
        return texture(.rg11b10Float, image.width, image.height, packed, 4)
    }

    /// Keeps only the rectangle that is not black.
    func patch(_ url: URL, trimmed: Bool) -> Patch? {
        guard let image = Self.pixels(url) else { return nil }
        var (x0, y0, x1, y1) = (0, 0, image.width, image.height)
        if trimmed {
            (x0, y0, x1, y1) = (image.width, image.height, 0, 0)
            for y in 0..<image.height {
                for x in 0..<image.width {
                    let i = (y * image.width + x) * 4
                    guard max(abs(image.data[i]), abs(image.data[i + 1]), abs(image.data[i + 2])) > 0.0004 else { continue }
                    (x0, y0, x1, y1) = (min(x0, x), min(y0, y), max(x1, x + 1), max(y1, y + 1))
                }
            }
            if x0 >= x1 { (x0, y0, x1, y1) = (0, 0, 1, 1) }
        }
        let (width, height) = (x1 - x0, y1 - y0)
        var part = [Float16](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            let from = ((y + y0) * image.width + x0) * 4
            part.replaceSubrange(y * width * 4..<(y + 1) * width * 4, with: image.data[from..<from + width * 4])
        }
        return texture(.rgba16Float, width, height, part, 8)
            .map { Patch(texture: $0, origin: SIMD2(Float(x0), Float(y0))) }
    }

    /// 48 slices side by side; the first row of the file has the highest green.
    func tone(_ url: URL) -> (any MTLTexture)? {
        let n = 48
        guard
            let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil), image.width == n * n, image.height == n,
            let data = image.dataProvider?.data as Data?, image.bitsPerComponent == 16
        else { return nil }
        let channels = image.bitsPerPixel / 16, stride = image.bytesPerRow
        let isLittle = image.bitmapInfo.contains(.byteOrder16Little)
        var cube = [UInt16](repeating: .max, count: n * n * n * 4)
        for b in 0..<n {
            for g in 0..<n {
                for r in 0..<n {
                    for c in 0..<3 {
                        let i = (n - 1 - g) * stride + ((b * n + r) * channels + c) * 2
                        let (first, second) = (UInt16(data[i]), UInt16(data[i + 1]))
                        cube[((b * n + g) * n + r) * 4 + c] = isLittle ? second << 8 | first : first << 8 | second
                    }
                }
            }
        }
        let descriptor = MTLTextureDescriptor()
        descriptor.textureType = .type3D
        descriptor.pixelFormat = .rgba16Unorm
        (descriptor.width, descriptor.height, descriptor.depth) = (n, n, n)
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        texture.replace(
            region: MTLRegionMake3D(0, 0, 0, n, n, n), mipmapLevel: 0, slice: 0, withBytes: cube,
            bytesPerRow: n * 8, bytesPerImage: n * n * 8)
        return texture
    }

    /// Square cover with mipmaps, on `queue`.
    /// The largest part of the picture with these proportions (width / height).
    func cover(_ image: CGImage, aspect: CGFloat = 1, queue: any MTLCommandQueue) -> (any MTLTexture)? {
        let fit = min(CGFloat(image.width) / aspect, CGFloat(image.height))
        let height = min(1024, max(64, fit)) * min(1, 1.5 / aspect)
        let (columns, rows) = (max(1, Int((height * aspect).rounded())), max(1, Int(height.rounded())))
        let context = Raster.context(width: columns, height: rows)
        context.interpolationQuality = .high
        context.setFillColor(gray: 0.9, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: columns, height: rows))
        let scale = max(CGFloat(columns) / CGFloat(image.width), CGFloat(rows) / CGFloat(image.height))
        let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        context.draw(image, in: CGRect(
            x: (CGFloat(columns) - size.width) / 2, y: (CGFloat(rows) - size.height) / 2,
            width: size.width, height: size.height))
        guard let bytes = context.data else { return nil }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm_srgb, width: columns, height: rows, mipmapped: true)
        guard let texture = device.makeTexture(descriptor: descriptor), let buffer = queue.makeCommandBuffer(),
            let blit = buffer.makeBlitCommandEncoder()
        else { return nil }
        texture.replace(
            region: MTLRegionMake2D(0, 0, columns, rows), mipmapLevel: 0, withBytes: bytes,
            bytesPerRow: context.bytesPerRow)
        blit.generateMipmaps(for: texture)
        blit.endEncoding()
        buffer.commit()
        return texture
    }

    private func texture<T: BitwiseCopyable>(
        _ format: MTLPixelFormat, _ width: Int, _ height: Int, _ data: [T], _ pixelSize: Int
    ) -> (any MTLTexture)? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: format, width: width, height: height, mipmapped: false)
        let texture = device.makeTexture(descriptor: descriptor)
        texture?.replace(
            region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: data,
            bytesPerRow: width * pixelSize)
        return texture
    }

    /// 10 bit images on a logarithmic scale, written by `scripts/realistic/pack.swift` with the same numbers.
    private static func logarithmic(_ url: URL) -> (width: Int, height: Int, data: [Float16])? {
        let (lowest, stops): (Float, Float) = (-10, 18)
        guard
            let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil), let space = image.colorSpace
        else { return nil }
        let (width, height) = (image.width, image.height)
        var codes = [UInt16](repeating: 0, count: width * height * 4)
        let drawn = codes.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(
                data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 16, bytesPerRow: width * 8,
                space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
                    | CGBitmapInfo.byteOrder16Little.rawValue)
            else { return false }
            context.setBlendMode(.copy)
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        // One entry per 12 bit code: more than the 10 bits of the file.
        let table = (0..<4096).map { code in
            Float16(max(exp2(Float(code) / 4095 * stops + lowest) - exp2(lowest), 0))
        }
        return (width, height, codes.map { table[Int($0 >> 4)] })
    }

    private static func pixels(_ url: URL) -> (width: Int, height: Int, data: [Float16])? {
        guard
            let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldAllowFloat: true] as CFDictionary),
            // The space of the file itself, so that no value is converted.
            let space = image.colorSpace
        else { return nil }
        let (width, height) = (image.width, image.height)
        var data = [Float16](repeating: 0, count: width * height * 4)
        let drawn = data.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(
                data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 16, bytesPerRow: width * 8,
                space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
                    | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue)
            else { return false }
            context.setBlendMode(.copy)
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? (width, height, data) : nil
    }

    /// Unsigned small float with a 5 bit exponent: a half without its sign and its last bits.
    private static func small(_ value: Float16, bits: Int) -> UInt32 {
        guard value > 0 else { return 0 }
        return UInt32(min(value, 60000).bitPattern) >> UInt32(10 - bits)
    }
}
