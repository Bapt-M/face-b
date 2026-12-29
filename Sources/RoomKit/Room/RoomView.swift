import AppKit
import QuartzCore
import SwiftUI

/// Shows a room, at 30 images per second at most, fewer when little moves and none when nothing does.
/// A scene can be shown by one view at a time.
public struct RoomView: View {
    private let scene: RoomScene

    public init(scene: RoomScene) { self.scene = scene }

    public var body: some View {
        RoomLayerView(scene: scene).ignoresSafeArea()
    }
}

private struct RoomLayerView: NSViewRepresentable {
    let scene: RoomScene

    func makeNSView(context: Context) -> RoomNSView { RoomNSView(scene: scene) }

    func updateNSView(_ view: RoomNSView, context: Context) { view.scene = scene }

    static func dismantleNSView(_ view: RoomNSView, coordinator: ()) { view.stop() }
}

final class RoomNSView: NSView {
    /// More pixels cost energy without a visible gain, even on a 5K screen.
    private static let pixelLimit: CGFloat = 3_700_000

    var scene: RoomScene {
        didSet {
            guard scene !== oldValue else { return }
            oldValue.onActivityChange = nil
            connect()
        }
    }

    private let metalLayer = CAMetalLayer()
    private var link: CADisplayLink?
    private var lastTime: CFTimeInterval?
    private var motionObserver: (any NSObjectProtocol)?
    private(set) var drawnFrames = 0

    init(scene: RoomScene) {
        self.scene = scene
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        connect()
        motionObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.scene.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func makeBackingLayer() -> CALayer { metalLayer }
    override var isOpaque: Bool { !scene.transparentBackground }

    private func connect() {
        metalLayer.device = scene.renderer?.device
        metalLayer.pixelFormat = RoomRenderer.pixelFormat
        metalLayer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        metalLayer.contentsGravity = .resize
        metalLayer.maximumDrawableCount = 2
        scene.onActivityChange = { [weak self] in self?.updateLink() }
        scene.setNeedsDisplay()
        updateLink()
    }

    func stop() {
        link?.invalidate()
        link = nil
        scene.onActivityChange = nil
        if let motionObserver { NSWorkspace.shared.notificationCenter.removeObserver(motionObserver) }
        motionObserver = nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link?.invalidate()
        link = nil
        guard window != nil else { return }
        let link = displayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
        resize()
    }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        resize()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        resize()
    }

    private func resize() {
        let scale = window?.backingScaleFactor ?? 2
        let pixels = bounds.width * bounds.height * scale * scale
        let factor = scale * min(1, (Self.pixelLimit / max(pixels, 1)).squareRoot())
        let size = CGSize(width: (bounds.width * factor).rounded(), height: (bounds.height * factor).rounded())
        guard size.width >= 1, size.height >= 1, size != metalLayer.drawableSize else { return }
        metalLayer.contentsScale = scale
        metalLayer.drawableSize = size
        scene.setNeedsDisplay()
    }

    private func updateLink() {
        guard let link else { return }
        let activity = scene.activity
        let isRunning = !scene.isPaused && (activity != .still || scene.needsDisplay)
        let rate = scene.frameRate
        if link.preferredFrameRateRange.maximum != rate {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: rate / 2, maximum: rate, preferred: rate)
        }
        guard link.isPaused == isRunning else { return }
        link.isPaused = !isRunning
        lastTime = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard !scene.isPaused, let renderer = scene.renderer, metalLayer.drawableSize.width >= 1 else {
            return updateLink()
        }
        let now = link.timestamp
        let elapsed = lastTime.map { now - $0 } ?? 1.0 / 30
        lastTime = now
        scene.advance(by: elapsed)
        renderer.isOpaque = !scene.transparentBackground
        metalLayer.isOpaque = !scene.transparentBackground
        if let drawable = metalLayer.nextDrawable() {
            scene.poseCamera(aspect: Float(metalLayer.drawableSize.width / metalLayer.drawableSize.height))
            let box = DrawableBox(drawable: drawable)
            do {
                try renderer.draw(into: drawable.texture, deltaTime: min(elapsed, 0.1)) { box.drawable.present() }
                scene.didDraw()
                drawnFrames += 1
            } catch {
                RoomAssets.log.error("Cannot draw the room: \(error.localizedDescription, privacy: .public)")
            }
        }
        updateLink()
    }
}

private struct DrawableBox: @unchecked Sendable {
    let drawable: any CAMetalDrawable
}
