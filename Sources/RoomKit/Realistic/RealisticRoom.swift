import AppKit
import FaceBCore
import Foundation
import ImageIO
import Metal
import QuartzCore
import SwiftUI

/// The room drawn from images computed beforehand: only the covers, the record label, the arm and the lamp change.
@MainActor
public final class RealisticRoom: DesktopRoom {
    typealias Light = RealisticPack.Light
    typealias Arm = RealisticFrame.Arm

    public var ambience: Ambience = .day {
        didSet {
            guard ambience != oldValue else { return }
            isLampOn = ambience == .night
            lightsChanged()
        }
    }

    public private(set) var isLampOn = false

    public var lampFollowsCover = false {
        didSet { if lampFollowsCover != oldValue { tintLamps() } }
    }

    public var framing: CameraFraming = .wide {
        didSet {
            guard framing != oldValue else { return }
            showFrame()
        }
    }

    public var isPaused = false {
        didSet {
            guard isPaused != oldValue else { return }
            if !isPaused { motion.apply(state, at: Date()) }
            onActivityChange?()
        }
    }

    /// Only the images of the frames are taken from it: the rest of the room is in the pack.
    public var layout: RoomLayout {
        didSet {
            guard layout != oldValue else { return }
            showPictures()
        }
    }

    var reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    var onActivityChange: (@MainActor () -> Void)?
    private(set) var needsDisplay = true
    let renderer: RealisticRenderer

    public let pack: RealisticPack
    private var frame: RealisticFrame
    /// The previous framing, under the new one while it appears.
    private var leaving: RealisticFrame?
    private var frameFade = 1.0
    private var frameLoad: Task<Void, Never>?
    private var motion = TurntableMotion()
    private var state = PlaybackState()
    private var night = 0.0
    private var lamp = 0.0
    /// The emission of the bulbs in the script that computes the images.
    private static let bulb = SIMD3<Float>(1, 0.56, 0.24)
    private var lampColor = LampColor(own: RealisticRoom.bulb)
    private var coverColor: SIMD3<Float>?
    private var settling = 0.0
    private var slots: [String: Slot] = [:]
    /// Position shown while the wanted one loads.
    private var shownArms: [(arm: Arm, weight: Float)] = [(.rest, 1)]

    private static let label = "label"

    /// A cover with its crossfade.
    @MainActor
    private final class Slot {
        let loader = CoverSlot()
        var texture: (any MTLTexture)?
        var before: (any MTLTexture)?
        var fade = 1.0
        /// For the frames only.
        var pictureLoad: Task<Void, Never>?
        var picturePath: String?
        var aspect: CGFloat = 1
    }

    public init?(pack: RealisticPack, layout: RoomLayout = RoomLayout()) {
        guard let first = CameraFraming.allCases.first(where: pack.shows), let renderer = RealisticRenderer(pack: pack) else { return nil }
        self.pack = pack
        self.renderer = renderer
        self.layout = layout
        framing = first
        frame = RealisticFrame(first, pack, renderer.images)
        for quad in pack.views.values.flatMap(\.quads) where slots[quad.name] == nil {
            slots[quad.name] = Slot()
            slots[quad.name]?.aspect = quad.aspect ?? 1
        }
        slots[Self.label] = Slot()
        showCovers(history: [], upcoming: [])
        showPictures()
        frameLoad = Task { [weak self] in await self?.fill() }
    }

    // MARK: Player

    public func apply(state: PlaybackState, history: [Track], upcoming: [Track]) {
        self.state = state
        motion.apply(state, at: Date())
        settling = max(settling, 4)
        showCovers(history: history, upcoming: upcoming)
        setNeedsDisplay()
    }

    private func showCovers(history: [Track], upcoming: [Track]) {
        show("previous", history.first, "backward.fill")
        show("current", state.track, "music.note")
        show("next", upcoming.first, "forward.fill")
        let stack = upcoming.isEmpty ? Array(history.dropFirst()) : Array(upcoming.dropFirst())
        let places = slots.keys.filter { $0.hasPrefix("stack") }.count
        // Closest first, like the sleeves of the stand.
        for i in 0..<places { show("stack\(i)", stack.indices.contains(i) ? stack[i] : nil, "music.note") }
        show(Self.label, state.track, nil)
    }

    private func show(_ name: String, _ track: Track?, _ symbol: String?) {
        guard let slot = slots[name] else { return }
        let content: CoverSlot.Content = track?.artwork.map { .cover($0) } ?? symbol.map { .symbol($0) } ?? .blank
        slot.loader.show(content, longestSide: 1024) { [weak self] content, image in
            guard let self else { return }
            // A cover often comes after its track: the light waits for it.
            if name == Self.label, image != nil || state.track == nil {
                coverColor = image.flatMap(CoverLight.color)
                tintLamps()
            }
            var picture = image
            if picture == nil {
                if case .symbol(let symbol) = content {
                    picture = TurntableTextures.placeholderImage(symbol: symbol)
                } else {
                    picture = symbol.map { TurntableTextures.placeholderImage(symbol: $0) } ?? TurntableTextures.plainLabelImage
                }
            }
            if let picture { put(picture, in: slot) }
        }
    }

    private func put(_ picture: CGImage, in slot: Slot) {
        guard let texture = renderer.images.cover(picture, aspect: slot.aspect, queue: renderer.queue) else { return }
        slot.before = slot.texture
        slot.texture = texture
        slot.fade = slot.before == nil || reduceMotion ? 1 : 0
        setNeedsDisplay()
    }

    private func showPictures() {
        for (index, object) in RoomScene.resolved(layout).objects.enumerated() {
            guard let slot = slots[RealisticPack.pictureName(index)] else { continue }
            guard slot.texture == nil && slot.pictureLoad == nil || slot.picturePath != object.photoPath else { continue }
            slot.pictureLoad?.cancel()
            slot.picturePath = object.photoPath
            slot.pictureLoad = Task { [weak self] in
                let image: CGImage? = if let path = object.photoPath { await RoomScene.readPhoto(path) } else { nil }
                guard !Task.isCancelled else { return }
                self?.put(image ?? RoomTextures.print(aspect: Float(slot.aspect)), in: slot)
            }
        }
    }

    // MARK: Light

    public func toggleLamp() {
        isLampOn.toggle()
        lightsChanged()
    }

    private func tintLamps() {
        guard lampColor.show(lampFollowsCover ? coverColor : nil, atOnce: reduceMotion || lamp == 0) else { return }
        setNeedsDisplay()
    }

    private var nightTarget: Double { ambience == .night ? 1 : 0 }
    private var lampTarget: Double { isLampOn ? 1 : 0 }

    private var lights: [Light] {
        var result: [Light] = []
        if night < 1 || nightTarget < 1 { result.append(.day) }
        if night > 0 || nightTarget > 0 { result.append(.night) }
        if lamp > 0 || lampTarget > 0 { result.append(.lamp) }
        return result
    }

    private func lightsChanged() {
        let previous = frameLoad
        frameLoad = Task { [weak self] in
            await previous?.value
            await self?.fill()
        }
    }

    private func fill() async {
        let frame = frame
        await frame.load(lights)
        for light in lights { await frame.load(.rest, light) }
        setNeedsDisplay()
    }

    // MARK: Framing

    private func showFrame() {
        let framing = framing
        let previous = frameLoad
        frameLoad = Task { [weak self] in
            await previous?.value
            guard let self, framing == self.framing, framing != frame.framing, pack.shows(framing) else { return }
            let next = RealisticFrame(framing, pack, renderer.images)
            await next.load(lights)
            for light in lights {
                await next.load(.rest, light)
                for (arm, _) in arms { await next.load(arm, light) }
            }
            guard framing == self.framing else { return }
            leaving = frame
            frame = next
            frameFade = reduceMotion ? 1 : 0
            if reduceMotion { leaving = nil }
            setNeedsDisplay()
        }
    }

    // MARK: Time

    private var isFading: Bool {
        night != nightTarget || lamp != lampTarget || lampColor.isChanging || frameFade < 1
            || slots.values.contains { $0.fade < 1 }
    }

    var isAnimating: Bool {
        guard !isPaused else { return false }
        return settling > 0 || isFading || state.isPlaying
    }

    /// The record needs 30 images per second to turn smoothly; they cost little here.
    var frameRate: Float { reduceMotion && !isFading && settling <= 0 ? 5 : 30 }

    func setNeedsDisplay() {
        needsDisplay = true
        if !isPaused { onActivityChange?() }
    }

    func advance(by dt: Double) {
        guard !isPaused, dt > 0 else { return }
        motion.advance(by: dt, reduceMotion: reduceMotion)
        settling = max(0, settling - dt)
        func step(_ value: Double, _ target: Double, _ duration: Double) -> Double {
            let amount = dt / duration
            return value < target ? min(target, value + amount) : max(target, value - amount)
        }
        // Lights wait for their images.
        if frame.has(lights) {
            let isChangingAmbience = night != nightTarget
            night = step(night, nightTarget, 2)
            lamp = step(lamp, lampTarget, isChangingAmbience ? 2 : 0.35)
            if !isFading { frame.drop(except: lights) }
        }
        if frameFade < 1 {
            frameFade = step(frameFade, 1, 0.9)
            if frameFade == 1 { leaving = nil }
        }
        lampColor.advance(by: dt)
        for slot in slots.values where slot.fade < 1 {
            slot.fade = step(slot.fade, 1, 0.8)
            if slot.fade == 1 { slot.before = nil }
        }
    }

    // MARK: Arm

    /// The computed positions around the real one. Weights add up to 1.
    private var arms: [(arm: Arm, weight: Float)] {
        let lift = motion.lift, yaw = motion.armYaw
        let end = TurntableGeometry.yaw(stylusRadius: TurntableGeometry.endRadius)
        let start = TurntableGeometry.yaw(stylusRadius: TurntableGeometry.startRadius)
        func pair(_ place: Double, _ count: Int, _ weight: Double, _ make: (Int) -> Arm) -> [(arm: Arm, weight: Float)] {
            let x = min(Double(count - 1), max(0, place * Double(count - 1)))
            let low = min(count - 2, Int(x)), t = x - Double(low)
            return [(make(low), Float((1 - t) * weight)), (make(low + 1), Float(t * weight))].filter { $0.weight > 0.001 }
        }
        let raised = pair(yaw / end, pack.raised, 1, Arm.raised)
        if abs(yaw) < abs(start) * 0.5 {
            let up = min(1, max(0, (lift - TurntableMotion.restLift) / (1 - TurntableMotion.restLift)))
            return [(.rest, Float(1 - up))].filter { $0.weight > 0.001 }
                + raised.map { ($0.arm, $0.weight * Float(up)) }.filter { $0.weight > 0.001 }
        }
        let radii = (TurntableGeometry.startRadius, TurntableGeometry.endRadius)
        let place = (radii.0 - motion.stylusRadius) / (radii.0 - radii.1)
        // Two positions mixed look blurred: stay on one, and pass quickly to the next.
        let x = place * Double(pack.lowered - 1), low = x.rounded(.down)
        let settled = (low + min(1, max(0, (x - low - 0.5) / 0.1 + 0.5))) / Double(pack.lowered - 1)
        return pair(settled, pack.lowered, 1 - lift, Arm.lowered)
            + raised.map { ($0.arm, $0.weight * Float(lift)) }.filter { $0.weight > 0.001 }
    }

    /// Keeps the last positions until every image of the new ones is there.
    private func updateArms(_ frame: RealisticFrame) {
        let wanted = arms
        var isReady = true
        for (arm, _) in wanted {
            for light in lights where frame.position(arm, light) == nil {
                isReady = false
                Task { [weak self] in
                    await frame.load(arm, light)
                    self?.setNeedsDisplay()
                }
            }
        }
        if isReady {
            shownArms = wanted
            frame.trim(around: wanted.map(\.arm))
        }
    }

    // MARK: Drawing

    /// One value per framing, in stops.
    private func exposure(_ framing: CameraFraming) -> Float {
        let (day, dark): (Double, Double) = switch framing {
        case _ where layout.decor == .desk: (-0.35, -0.45)
        case .near: (-0.35, 0.3)
        case .wide: (0.1, 0.75)
        case .mid: (-0.1, 0.55)
        case .close: (-0.35, 0.3)
        case .television: (-0.35, 0.3)
        }
        return Float(pow(2, day + (dark - day) * Self.smooth(night)))
    }

    private static func smooth(_ t: Double) -> Double { t * t * (3 - 2 * t) }

    private func pass(_ frame: RealisticFrame, _ size: CGSize, opacity: Double) -> RealisticRenderer.Pass {
        typealias U = RealisticRenderer.Uniforms
        var u = U()
        var textures: [(any MTLTexture)?] = Array(repeating: nil, count: RealisticRenderer.textureCount)
        let (scale, origin) = pack.placement(in: size, frame.framing)
        u.origin = SIMD2(Float(-origin.x / scale), Float(-origin.y / scale))
        u.step = SIMD2(repeating: Float(1 / scale))
        u.size = SIMD2(Float(pack.size.width), Float(pack.size.height))
        let view = frame.view
        let rect = view.labelRect.map(Float.init)
        u.labelRect = SIMD4(rect[0], rect[1], rect[2], rect[3])
        u.lampTint = SIMD4(lampColor.value / Self.bulb, 0)
        u.exposure = SIMD4(exposure(frame.framing), 1.6 / 255, 0, 0)

        let weights: [Light: Double] = [
            .day: Self.smooth(1 - night), .night: Self.smooth(night), .lamp: Self.smooth(lamp),
        ]
        for (l, light) in Light.allCases.enumerated() {
            guard let room = frame.rooms[light], let weight = weights[light], weight > 0 else { continue }
            u.light[l] = Float(weight)
            (textures[l], textures[3 + l]) = (room.base, room.gain)
            for (a, shown) in shownArms.prefix(4).enumerated() {
                guard let position = frame.position(shown.arm, light) else { continue }
                let i = a * 3 + l
                (textures[6 + i], textures[18 + i]) = (position.delta.texture, position.label.texture)
                let corner = position.delta.origin + SIMD2(Float(view.crop[0]), Float(view.crop[1]))
                U.set(&u.armRect, i, SIMD4(corner.x, corner.y, 0, 0))
            }
        }
        for (a, shown) in shownArms.prefix(4).enumerated() { u.armWeight[a] = shown.weight }

        func put(_ slot: Slot?, _ i: Int) {
            textures[30 + i] = slot?.texture
            textures[31 + U.maxQuads + i] = slot?.before ?? slot?.texture
        }
        for (i, quad) in view.quads.prefix(U.maxQuads).enumerated() {
            let slot = slots[quad.name]
            put(slot, i)
            U.set(&u.fades, i, SIMD4(Float(Self.smooth(slot?.fade ?? 1)), 0, 0, 0))
            for row in 0..<3 { U.set(&u.quadH, i * 3 + row, SIMD4(quad.h[row * 3], quad.h[row * 3 + 1], quad.h[row * 3 + 2], 0)) }
        }
        put(slots[Self.label], U.maxQuads)
        for row in 0..<3 {
            U.set(&u.labelH, row, SIMD4(view.label[row * 3], view.label[row * 3 + 1], view.label[row * 3 + 2], 0))
        }
        u.counts = SIMD4(Float(min(U.maxQuads, view.quads.count)), Float(min(4, shownArms.count)), 0, 0)
        let angle = Float(motion.platterAngle) * .pi / 180
        u.spin = SIMD4(cos(angle), sin(angle), Float(Self.smooth(slots[Self.label]?.fade ?? 1)), Float(opacity))
        return .init(uniforms: u, textures: textures)
    }

    /// `nil` until the first images are there.
    func passes(size: CGSize) -> [RealisticRenderer.Pass]? {
        guard !frame.rooms.isEmpty else { return nil }
        updateArms(frame)
        needsDisplay = false
        var result: [RealisticRenderer.Pass] = []
        if let leaving { result.append(pass(leaving, size, opacity: 1)) }
        result.append(pass(frame, size, opacity: leaving == nil ? 1 : Self.smooth(frameFade)))
        return result
    }

    // MARK: Questions from the app

    public func hotspotRect(_ hotspot: Hotspot, viewSize: CGSize) -> CGRect? {
        guard let view = pack.views[framing], viewSize.width > 0, viewSize.height > 0 else { return nil }
        /// Around every sleeve whose name starts with `prefix`.
        func box(_ prefix: String) -> CGRect? {
            let corners = view.quads.filter { $0.name.hasPrefix(prefix) && $0.corners.count == 4 }.flatMap(\.corners)
            guard !corners.isEmpty else { return nil }
            let xs = corners.map { $0[0] }, ys = corners.map { $0[1] }
            return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
        }
        func rect(_ b: [CGFloat]) -> CGRect { CGRect(x: b[0], y: b[1], width: b[2] - b[0], height: b[3] - b[1]) }
        let found: CGRect? = switch hotspot {
        case .previous: box("previous")
        case .next: box("next")
        case .turntable: rect(view.turntable)
        case .lamp: view.lamp.flatMap { $0.count == 4 ? rect($0) : nil }
        case .current: box("current")
        case .stack: box("stack")
        }
        let (scale, origin) = pack.placement(in: viewSize, framing)
        guard let found else { return nil }
        let shown = CGRect(
            x: found.minX * scale + origin.x, y: found.minY * scale + origin.y,
            width: found.width * scale, height: found.height * scale
        ).intersection(CGRect(origin: .zero, size: viewSize))
        return shown.isNull || shown.width < 4 || shown.height < 4 ? nil : shown
    }

    public func waitUntilLoaded() async {
        await frameLoad?.value
        for slot in slots.values {
            await slot.loader.finish()
            await slot.pictureLoad?.value
        }
    }

    /// Jumps to the end of every fade and draws one image.
    public func snapshot(size: CGSize) async -> CGImage? {
        await waitUntilLoaded()
        (night, lamp, frameFade, leaving) = (nightTarget, lampTarget, 1, nil)
        lampColor.finish()
        for slot in slots.values { (slot.fade, slot.before) = (1, nil) }
        for (arm, _) in arms { for light in lights { await frame.load(arm, light) } }
        let (width, height) = (Int(size.width), Int(size.height))
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: RealisticRenderer.pixelFormat, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget]
        descriptor.storageMode = .shared
        guard let target = renderer.device.makeTexture(descriptor: descriptor), let passes = passes(size: size),
            renderer.drawAndWait(passes, into: target)
        else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        target.getBytes(&pixels, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        return pixels.withUnsafeMutableBytes {
            CGContext(
                data: $0.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)?.makeImage()
        }
    }
}
