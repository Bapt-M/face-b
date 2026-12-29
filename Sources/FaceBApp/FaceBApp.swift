import AppKit

@main
@MainActor
final class FaceBApp: NSObject, NSApplicationDelegate {
    private var controller: AppController?

    static func main() {
        let app = NSApplication.shared
        let delegate = FaceBApp()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let controller = AppController(player: makePlayer())
        self.controller = controller
        NSApp.mainMenu = MainMenu.make(settings: controller, action: #selector(AppController.openSettingsFromMenu))
        controller.start()
        #if DEBUG
        DebugHarness.run(controller)
        #endif
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller?.stop()
    }
}
