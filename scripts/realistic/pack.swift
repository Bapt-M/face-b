// Shrinks the large images made by bake.py: linear EXR in, 10 bit HEIC on a logarithmic scale out.
// Usage: swiftc -O pack.swift -o pack && ./pack <bake folder> <pack folder>
// The scale must stay the same as in Sources/RoomKit/Realistic/RealisticImages.swift.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let lowest: Float = -10
let stops: Float = 18
let offset = exp2(lowest)

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

/// Half floats, four per pixel, from the top left. No value is converted.
func read(_ url: URL, float: Bool) -> (pixels: [Float16], codes: [UInt16], width: Int, height: Int, space: CGColorSpace) {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
        let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldAllowFloat: float] as CFDictionary),
        let space = image.colorSpace
    else { fail("Cannot read \(url.lastPathComponent)") }
    let (width, height) = (image.width, image.height)
    var pixels = [Float16](), codes = [UInt16]()
    func draw(_ data: UnsafeMutableRawPointer?, _ info: UInt32) {
        let context = CGContext(
            data: data, width: width, height: height, bitsPerComponent: 16, bytesPerRow: width * 8, space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue | info)
        context?.setBlendMode(.copy)
        context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    }
    if float {
        pixels = [Float16](repeating: 0, count: width * height * 4)
        draw(&pixels, CGBitmapInfo.floatComponents.rawValue)
    } else {
        codes = [UInt16](repeating: 0, count: width * height * 4)
        draw(&codes, 0)
    }
    return (pixels, codes, width, height, space)
}

/// What the app shows for a packed image: HEIC is not exact, and a texture keeps only 5 or 6 bits per value.
func shown(_ url: URL) -> [Float] {
    let image = read(url, float: false)
    return image.codes.enumerated().map { i, code in
        let value = max(exp2(Float(code >> 4) / 4095 * stops + lowest) - offset, 0)
        let lost: UInt16 = i % 4 == 2 ? 5 : 4
        return Float(Float16(bitPattern: Float16(value).bitPattern & ~((1 << lost) - 1)))
    }
}

/// Where the arm hides or leaves a bright reflection, a small error of the base is large next to what must be seen:
/// the difference is taken from what the app shows.
func correct(_ from: URL, _ to: URL, base: [Float], packed: [Float], width: Int, crop: [Int]) {
    var image = read(from, float: true)
    guard image.width == crop[2] - crop[0], image.height == crop[3] - crop[1] else { fail("\(from.lastPathComponent): wrong size") }
    var isChanged = false
    for y in 0..<image.height {
        for x in 0..<image.width {
            let i = (y * image.width + x) * 4, j = ((y + crop[1]) * width + x + crop[0]) * 4
            guard (0..<3).contains(where: { image.pixels[i + $0] != 0 }) else { continue }
            for c in 0..<3 {
                let wanted = max(base[j + c] + Float(image.pixels[i + c]), 0)
                guard abs(packed[j + c] - base[j + c]) > 0.04 * (wanted + 0.004) else { continue }
                image.pixels[i + c] = Float16(wanted - packed[j + c])
                isChanged = true
            }
        }
    }
    guard isChanged else { return try! FileManager.default.copyItem(at: from, to: to) }
    let writer = CGContext(
        data: &image.pixels, width: image.width, height: image.height, bitsPerComponent: 16, bytesPerRow: image.width * 8,
        space: image.space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.floatComponents.rawValue
            | CGBitmapInfo.byteOrder16Little.rawValue)
    guard let result = writer?.makeImage(),
        let destination = CGImageDestinationCreateWithURL(to as CFURL, "com.ilm.openexr-image" as CFString, 1, nil)
    else { fail("Cannot write \(to.lastPathComponent)") }
    // 4: PIZ, as in bake.py.
    let options = [kCGImagePropertyOpenEXRDictionary: [kCGImagePropertyOpenEXRCompression: 4]]
    CGImageDestinationAddImage(destination, result, options as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { fail("Cannot write \(to.lastPathComponent)") }
}

func convert(_ from: URL, _ to: URL, quality: Double) {
    let (linear, _, width, height, _) = read(from, float: true)
    var codes = linear.map { value in
        UInt16(min(max((log2(max(Float(value), 0) + offset) - lowest) / stops, 0), 1) * 65535)
    }
    let writer = CGContext(
        data: &codes, width: width, height: height, bitsPerComponent: 16, bytesPerRow: width * 8,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue)
    guard let coded = writer?.makeImage(),
        let destination = CGImageDestinationCreateWithURL(to as CFURL, UTType.heic.identifier as CFString, 1, nil)
    else { fail("Cannot write \(to.lastPathComponent)") }
    CGImageDestinationAddImage(destination, coded, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { fail("Cannot write \(to.lastPathComponent)") }
}

guard CommandLine.arguments.count == 3 else { fail("Usage: pack <bake folder> <pack folder>") }
let input = URL(fileURLWithPath: CommandLine.arguments[1]), output = URL(fileURLWithPath: CommandLine.arguments[2])
let files = FileManager.default
try files.createDirectory(at: output, withIntermediateDirectories: true)
let all = try files.contentsOfDirectory(at: input, includingPropertiesForKeys: nil)
for file in all {
    let name = file.deletingPathExtension().lastPathComponent
    let isLarge = name.hasSuffix(".base") || name.hasSuffix(".gain")
    let target = output.appendingPathComponent(isLarge ? name + ".heic" : file.lastPathComponent)
    guard isLarge || name.hasSuffix(".label") || ["scene.json", "tone.png"].contains(file.lastPathComponent) else { continue }
    if files.fileExists(atPath: target.path) { try files.removeItem(at: target) }
    if isLarge { convert(file, target, quality: name.hasSuffix(".base") ? 1 : 0.92) } else { try files.copyItem(at: file, to: target) }
}

struct Scene: Decodable {
    struct View: Decodable { var crop: [Int] }
    var width: Int
    var views: [String: View]
}
let scene = try JSONDecoder().decode(Scene.self, from: Data(contentsOf: input.appendingPathComponent("scene.json")))
for (view, place) in scene.views {
    for light in ["day", "night", "lamp"] {
        let stem = "\(view)-\(light)"
        let base = read(input.appendingPathComponent(stem + ".base.exr"), float: true).pixels.map { max(Float($0), 0) }
        let packed = shown(output.appendingPathComponent(stem + ".base.heic"))
        for file in all where file.lastPathComponent.hasPrefix(stem + "-") && file.lastPathComponent.hasSuffix(".delta.exr") {
            let target = output.appendingPathComponent(file.lastPathComponent)
            if files.fileExists(atPath: target.path) { try files.removeItem(at: target) }
            correct(file, target, base: base, packed: packed, width: scene.width, crop: place.crop)
        }
    }
}
