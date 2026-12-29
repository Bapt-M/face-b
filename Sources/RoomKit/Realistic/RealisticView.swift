import AppKit
import QuartzCore
import SwiftUI

public struct RealisticView: View {
    private let room: RealisticRoom

    public init(room: RealisticRoom) { self.room = room }

    public var body: some View { RealisticLayerView(room: room).ignoresSafeArea() }
}

private struct RealisticLayerView: NSViewRepresentable {
    let room: RealisticRoom

    func makeNSView(context: Context) -> RealisticNSView { RealisticNSView(room: room) }
    func updateNSView(_ view: RealisticNSView, context: Context) {}
    static func dismantleNSView(_ view: RealisticNSView, coordinator: ()) { view.stop() }
}

final class RealisticNSView: NSView {
    private static let pixelLimit: CGFloat = 4_100_000

    private let room: RealisticRoom
    private let metalLayer = CAMetalLayer()
    private var link: CADisplayLink?
    private var lastTime: CFTimeInterval?
    private var motionObserver: (any NSObjectProtocol)?

    init(room: RealisticRoom) {
        self.room = room
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        metalLayer.device = room.renderer.device
        metalLayer.pixelFormat = RealisticRenderer.pixelFormat
        metalLayer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        metalLayer.maximumDrawableCount = 2
        metalLayer.isOpaque = true
        metalLayer.backgroundColor = .black
        room.onActivityChange = { [weak self] in self?.updateLink() }
        motionObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.room.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                self?.room.setNeedsDisplay()
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func makeBackingLayer() -> CALayer { metalLayer }
    override var isOpaque: Bool { true }

    func stop() {
        link?.invalidate()
        link = nil
        room.onActivityChange = nil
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
        updateLink()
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
        room.setNeedsDisplay()
    }

    private func updateLink() {
        guard let link else { return }
        let isRunning = !room.isPaused && (room.isAnimating || room.needsDisplay)
        let rate = room.frameRate
        if link.preferredFrameRateRange.maximum != rate {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: rate / 2, maximum: rate, preferred: rate)
        }
        guard link.isPaused == isRunning else { return }
        link.isPaused = !isRunning
        lastTime = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard !room.isPaused, metalLayer.drawableSize.width >= 1 else { return updateLink() }
        let elapsed = lastTime.map { link.timestamp - $0 } ?? 1.0 / 30
        lastTime = link.timestamp
        room.advance(by: elapsed)
        if let passes = room.passes(size: metalLayer.drawableSize), let drawable = metalLayer.nextDrawable() {
            _ = room.renderer.draw(passes, into: drawable.texture, present: drawable)
        }
        updateLink()
    }
}
