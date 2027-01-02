import AppKit
import FaceBCore

@MainActor
public final class MenuBarController: NSObject, NSMenuDelegate {
    public weak var delegate: DesktopShellDelegate?

    public var playback = PlaybackState() {
        didSet { rebuild() }
    }

    public var settings = AppSettings() {
        didSet { rebuild() }
    }
    public var savedDecors: [SavedDecor] = [] {
        didSet { rebuild() }
    }
    /// The saved decor that is on screen, unchanged.
    public var shownDecor: UUID? {
        didSet { rebuild() }
    }

    /// False when commands would not reach the player of the track shown.
    public var canControl = true {
        didSet { rebuild() }
    }

    /// Optional message such as "Aucun lecteur ouvert".
    public var statusLine: String? {
        didSet { rebuild() }
    }

    let menu = NSMenu()
    private var statusItem: NSStatusItem?

    public init(delegate: DesktopShellDelegate? = nil) {
        self.delegate = delegate
        super.init()
        menu.autoenablesItems = false
        menu.delegate = self
    }

    public func start() {
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "opticaldisc", accessibilityDescription: "Face B")
        item.button?.setAccessibilityLabel("Face B")
        item.menu = menu
        statusItem = item
        rebuild()
    }

    public func stop() {
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
        statusItem = nil
    }

    public func menuNeedsUpdate(_ menu: NSMenu) { rebuild() }

    func rebuild() {
        let state = MenuState(playback: playback, statusLine: statusLine, canControl: canControl)
        menu.removeAllItems()

        let title = info(state.title)
        title.toolTip = playback.track?.title
        menu.addItem(title)
        if let artist = state.artist {
            let item = info(artist)
            item.toolTip = playback.track?.artist
            menu.addItem(item)
        }
        if let status = state.statusLine { menu.addItem(info(status)) }
        menu.addItem(.separator())

        menu.addItem(item("Précédent", enabled: state.transportEnabled) { [weak self] in
            self?.delegate?.shellSend(.previous)
        })
        menu.addItem(item(state.playPauseTitle, enabled: state.transportEnabled) { [weak self] in
            self?.delegate?.shellSend(.togglePlayPause)
        })
        menu.addItem(item("Suivant", enabled: state.transportEnabled) { [weak self] in
            self?.delegate?.shellSend(.next)
        })
        menu.addItem(.separator())

        menu.addItem(submenu("Ambiance", AmbienceMode.allCases.map { mode in
            item(mode.label, checked: settings.ambience == mode) { [weak self] in
                self?.change { $0.ambience = mode }
            }
        }))
        menu.addItem(submenu("Décor", decorItems()))
        menu.addItem(submenu("Cadrage", CameraFraming.allCases.map { framing in
            item(framing.label, checked: settings.framing == framing) { [weak self] in
                self?.change { $0.framing = framing }
            }
        }))
        menu.addItem(item("Lampe aux couleurs de la pochette", checked: settings.lampFollowsCover) { [weak self] in
            self?.change { $0.lampFollowsCover.toggle() }
        })
        menu.addItem(item("Fond transparent", checked: settings.transparentBackground) { [weak self] in
            self?.change { $0.transparentBackground.toggle() }
        })
        menu.addItem(item("Paroles", checked: settings.showsLyrics) { [weak self] in
            self?.change { $0.showsLyrics.toggle() }
        })

        let screens = DisplayInfo.connected()
        menu.addItem(submenu("Écrans", screens.map { screen in
            // The choice itself: a screen that only stands in for a missing one stays unchecked.
            let isOn = settings.enabledDisplayIDs?.contains(screen.id) ?? true
            return item(screen.name, checked: isOn) { [weak self] in
                self?.change {
                    $0.enabledDisplayIDs = ScreenSelection.setting(
                        screen.id, enabled: !isOn, in: $0.enabledDisplayIDs, connected: screens)
                }
            }
        }))
        menu.addItem(.separator())

        menu.addItem(item("Aménager…") { [weak self] in self?.delegate?.shellArrangeRoom() })
        menu.addItem(item("Réglages…", key: ",") { [weak self] in self?.delegate?.shellOpenSettings() })
        menu.addItem(.separator())
        menu.addItem(item("Quitter", key: "q") { [weak self] in self?.delegate?.shellQuit() })
    }

    private func decorItems() -> [NSMenuItem] {
        var items = Decor.allCases.map { decor in
            item(decor.label, checked: settings.decor == decor) { [weak self] in
                self?.change { $0.use(decor) }
            }
        }
        items.append(.separator())
        items += savedDecors.map { saved in
            item(saved.name, checked: saved.id == shownDecor) { [weak self] in
                self?.delegate?.shellRestoreDecor(saved.id)
            }
        }
        if !savedDecors.isEmpty { items.append(.separator()) }
        items.append(item("Enregistrer le décor actuel…") { [weak self] in self?.delegate?.shellSaveDecor() })
        if !savedDecors.isEmpty {
            items.append(submenu("Supprimer", savedDecors.map { saved in
                item(saved.name + "…") { [weak self] in self?.delegate?.shellDeleteDecor(saved.id) }
            }))
        }
        return items
    }

    private func change(_ edit: (inout AppSettings) -> Void) {
        var copy = settings
        edit(&copy)
        delegate?.shellUpdate(copy)
    }

    private func info(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func item(
        _ title: String, key: String = "", enabled: Bool = true, checked: Bool = false,
        action: @escaping () -> Void
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(performItem), keyEquivalent: key)
        item.target = self
        item.isEnabled = enabled
        item.state = checked ? .on : .off
        item.representedObject = MenuAction(run: action)
        return item
    }

    private func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let child = NSMenu(title: title)
        child.autoenablesItems = false
        items.forEach(child.addItem)
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = child
        return item
    }

    @objc private func performItem(_ sender: NSMenuItem) {
        (sender.representedObject as? MenuAction)?.run()
    }
}

private final class MenuAction {
    let run: () -> Void
    init(run: @escaping () -> Void) { self.run = run }
}
