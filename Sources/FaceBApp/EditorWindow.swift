import AppKit
import Editor
import FaceBCore
import RoomKit
import SwiftUI

/// The "Aménager" window. The room it shows belongs to it alone and is rebuilt at each opening.
@MainActor
final class EditorWindow: NSObject, NSWindowDelegate {
    private(set) var window: NSWindow?
    private(set) var scene: RoomScene?

    func show(
        store: LayoutStore, ambience: Ambience,
        onChange: @escaping @MainActor (RoomLayout, [AssetDescriptor]) -> Void
    ) {
        // Without a Dock icon the window could not be found again once behind others.
        NSApp.setActivationPolicy(.regular)
        if let window {
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            return
        }
        let layout = RoomScene.resolved(store.load())
        let scene = RoomScene(catalog: EditorCatalog.descriptors(), layout: layout)
        scene.framing = layout.decor.defaultFraming
        scene.ambience = ambience
        let view = EditorView(scene: scene, store: store, onChange: onChange) { [weak self] in
            self?.window?.close()
        }
        let host = NSHostingController(rootView: view)
        host.sizingOptions = []
        let window = NSWindow(contentViewController: host)
        window.title = "Aménager"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 960, height: 560)
        window.setContentSize(NSSize(width: 1200, height: 720))
        window.delegate = self
        window.center()
        self.window = window
        self.scene = scene
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        scene?.isPaused = !(window?.occlusionState.contains(.visible) ?? false)
    }

    func windowWillClose(_ notification: Notification) {
        scene?.isPaused = true
        let closing = window
        window = nil
        scene = nil
        // Later: other observers of the closing window still have to save the layout.
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                closing?.contentViewController = nil
                if self.window == nil { NSApp.setActivationPolicy(.accessory) }
            }
        }
    }
}
