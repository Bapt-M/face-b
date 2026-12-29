import AppKit
import FaceBCore
import Observation

@MainActor
@Observable
public final class SettingsModel {
    /// Set by the app; only user edits are sent to the delegate.
    public var settings: AppSettings
    /// Set by the app.
    public var realistic = RealisticStatus.ready
    /// Set by the app.
    public var lyrics = LyricsStatus.idle
    public private(set) var screens: [DisplayInfo] = []
    public private(set) var loginMessage: String?

    @ObservationIgnored public weak var delegate: DesktopShellDelegate?
    @ObservationIgnored private let loginItem: any LoginItem

    public init(
        settings: AppSettings, delegate: DesktopShellDelegate? = nil, loginItem: any LoginItem = SystemLoginItem()
    ) {
        self.settings = settings
        self.delegate = delegate
        self.loginItem = loginItem
    }

    public func refreshScreens() { screens = DisplayInfo.connected() }

    func update(_ edit: (inout AppSettings) -> Void) {
        var copy = settings
        edit(&copy)
        guard copy != settings else { return }
        settings = copy
        delegate?.shellUpdate(copy)
    }

    func isScreenEnabled(_ id: String) -> Bool {
        settings.enabledDisplayIDs?.contains(id) ?? true
    }

    func setScreen(_ id: String, enabled: Bool) {
        update {
            $0.enabledDisplayIDs = ScreenSelection.setting(
                id, enabled: enabled, in: $0.enabledDisplayIDs, connected: screens)
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        loginMessage = nil
        do {
            try loginItem.setEnabled(enabled)
        } catch {
            let verb = enabled ? "activer" : "désactiver"
            loginMessage = "Impossible d’\(verb) l’ouverture à la connexion. "
                + "Placez Face B dans le dossier Applications, puis réessayez. (\(error.localizedDescription))"
            return
        }
        if enabled && loginItem.status == .requiresApproval {
            loginMessage = "Autorisez Face B dans Réglages Système > Général > Ouverture."
        }
        update { $0.launchAtLogin = enabled }
    }
}
