import AppKit
import RoomKit
import SwiftUI

/// The 3D view with the mouse and keyboard of the editor on top.
struct RoomCanvas: View {
    let model: EditorModel

    var body: some View {
        ZStack {
            RoomView(scene: model.scene)
            CanvasInput(model: model, selection: model.selection)
            SelectionRing(model: model)
        }
        .clipped()
    }
}

/// A frame around the selected object.
private struct SelectionRing: View {
    let model: EditorModel

    var body: some View {
        GeometryReader { space in
            // The scene is not observable: these tell when the object or the camera may have moved.
            let _ = (model.layout, model.orbitCamera, model.loadCount)
            if let id = model.selection, let rect = model.scene.rect(of: id, viewSize: space.size) {
                let frame = rect.insetBy(dx: -6, dy: -6)
                RoundedRectangle(cornerRadius: 8)
                    .stroke(.white, lineWidth: 4)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.accentColor, lineWidth: 2))
                    .frame(width: frame.width, height: frame.height)
                    .position(x: frame.midX, y: frame.midY)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct CanvasInput: NSViewRepresentable {
    let model: EditorModel
    let selection: UUID?

    func makeNSView(context: Context) -> CanvasNSView { CanvasNSView(model: model) }

    // Selecting from a list or adding an object must leave the keyboard ready.
    func updateNSView(_ view: CanvasNSView, context: Context) {
        guard view.selection != selection else { return }
        view.selection = selection
        if selection != nil { view.window?.makeFirstResponder(view) }
    }
}

final class CanvasNSView: NSView {
    private let model: EditorModel
    var selection: UUID?
    private var start = CGPoint.zero
    private var dragged = false
    private var onObject = false
    private var closeObserver: (any NSObjectProtocol)?

    init(model: EditorModel) {
        self.model = model
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Vue 3D de la pièce")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        model.viewSize = size
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // Closing the window must not lose the last change.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
        closeObserver = window.map { window in
            NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification, object: window, queue: .main
            ) { [model] _ in
                MainActor.assumeIsolated { model.flush() }
            }
        }
    }

    private func point(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        dragged = false
        start = point(event)
        if let id = model.scene.object(at: start, viewSize: bounds.size) {
            onObject = true
            model.beginDrag(id, at: start, viewSize: bounds.size)
        } else {
            onObject = false
        }
    }

    override func mouseDragged(with event: NSEvent) {
        // A click must not shift the object by a hair.
        let now = point(event)
        guard dragged || hypot(now.x - start.x, now.y - start.y) > 3 else { return }
        dragged = true
        if onObject {
            model.drag(to: point(event), viewSize: bounds.size)
        } else {
            orbit(event)
        }
    }

    override func mouseUp(with event: NSEvent) {
        if onObject {
            model.endGesture()
        } else if !dragged {
            model.selection = nil
        }
    }

    override func rightMouseDragged(with event: NSEvent) { orbit(event) }

    private func orbit(_ event: NSEvent) {
        model.orbit(by: CGSize(width: event.deltaX, height: event.deltaY), viewSize: bounds.size)
    }

    override func scrollWheel(with event: NSEvent) {
        let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 10
        model.zoom(by: Float(exp(delta * 0.004)), viewSize: bounds.size)
    }

    override func magnify(with event: NSEvent) {
        model.zoom(by: Float(1 + event.magnification), viewSize: bounds.size)
    }

    override func keyDown(with event: NSEvent) {
        guard !event.modifierFlags.contains(.command) else { return super.keyDown(with: event) }
        let large = event.modifierFlags.contains(.shift)
        let step: Float = large ? 0.1 : 0.02
        switch event.specialKey {
        case .leftArrow: model.nudge(right: -step, away: 0)
        case .rightArrow: model.nudge(right: step, away: 0)
        case .upArrow: model.nudge(right: 0, away: step)
        case .downArrow: model.nudge(right: 0, away: -step)
        case .delete, .deleteForward, .backspace: model.removeSelection()
        default:
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "r": model.rotateSelection(by: large ? -15 : 15)
            case "+", "=": model.scaleSelection(by: 1.05)
            case "-": model.scaleSelection(by: 1 / 1.05)
            case "\u{1b}": model.selection = nil
            default: super.keyDown(with: event)
            }
        }
    }
}
