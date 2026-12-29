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

func convert(_ from: URL, _ to: URL, quality: Double) {
    guard let source = CGImageSourceCreateWithURL(from as CFURL, nil),
        let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldAllowFloat: true] as CFDictionary),
        let space = image.colorSpace
    else { fail("Cannot read \(from.lastPathComponent)") }
    let (width, height) = (image.width, image.height)
    let area = CGRect(x: 0, y: 0, width: width, height: height)
    var linear = [Float16](repeating: 0, count: width * height * 4)
    let reader = CGContext(
        data: &linear, width: width, height: height, bitsPerComponent: 16, bytesPerRow: width * 8, space: space,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.floatComponents.rawValue
            | CGBitmapInfo.byteOrder16Little.rawValue)
    reader?.setBlendMode(.copy)
    reader?.draw(image, in: area)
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
for file in try files.contentsOfDirectory(at: input, includingPropertiesForKeys: nil) {
    let name = file.deletingPathExtension().lastPathComponent
    let isLarge = name.hasSuffix(".base") || name.hasSuffix(".gain")
    let target = output.appendingPathComponent(isLarge ? name + ".heic" : file.lastPathComponent)
    let isSmall = name.hasSuffix(".delta") || name.hasSuffix(".label")
    guard isLarge || isSmall || ["scene.json", "tone.png"].contains(file.lastPathComponent) else { continue }
    if files.fileExists(atPath: target.path) { try files.removeItem(at: target) }
    if isLarge { convert(file, target, quality: name.hasSuffix(".base") ? 1 : 0.92) } else { try files.copyItem(at: file, to: target) }
}
