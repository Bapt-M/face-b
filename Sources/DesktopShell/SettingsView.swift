import AppKit
import FaceBCore
import SwiftUI

public struct SettingsView: View {
    private let model: SettingsModel

    public init(model: SettingsModel) {
        self.model = model
    }

    public var body: some View {
        Form {
            Section("Apparence") {
                Picker("Ambiance", selection: binding(\.ambience)) {
                    ForEach(AmbienceMode.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Picker("Décor", selection: Binding(
                    get: { model.settings.decor }, set: { decor in model.update { $0.use(decor) } })
                ) {
                    ForEach(Decor.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Picker("Cadrage", selection: binding(\.framing)) {
                    ForEach(CameraFraming.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Toggle("Lampe aux couleurs de la pochette", isOn: binding(\.lampFollowsCover))
                Toggle("Fond transparent", isOn: binding(\.transparentBackground))
                Toggle("Rendu réaliste", isOn: binding(\.isRealistic))
                if model.settings.isRealistic { realistic }
            }
            Section("Paroles") {
                Toggle("Afficher les paroles", isOn: binding(\.showsLyrics))
                caption("Envoie le titre, l’artiste et la durée du morceau en cours à lrclib.net, "
                    + "une base de paroles libre et sans compte.")
                if model.settings.showsLyrics { lyrics }
            }
            Section("Interaction") {
                Toggle("Zones cliquables sur le bureau", isOn: binding(\.clickZonesEnabled))
                caption("Une zone cliquable peut recouvrir une icône du bureau placée en dessous : "
                    + "déplacez l’icône ou désactivez les zones.")
            }
            Section("Lecteurs suivis") {
                ForEach(MusicPlayer.allCases, id: \.self) { player in
                    Toggle(player.name, isOn: Binding(
                        get: { model.settings.players.contains(player) },
                        set: { isOn in
                            model.update {
                                if isOn { $0.players.insert(player) } else { $0.players.remove(player) }
                            }
                        }))
                }
                Toggle("Réagir à toutes les applications", isOn: binding(\.allowAllApps))
                caption("Les navigateurs ne sont jamais suivis, même avec cette option.")
            }
            Section("Deezer") {
                Toggle("Afficher les pochettes des prochains morceaux", isOn: binding(\.showsUpcoming))
                caption("Lit la file d’attente enregistrée par Deezer sur ce Mac et demande les pochettes à Deezer, "
                    + "avec le numéro des morceaux seulement.")
            }
            Section("Écrans") {
                ForEach(model.screens) { screen in
                    Toggle(screen.name, isOn: Binding(
                        get: { model.isScreenEnabled(screen.id) },
                        set: { model.setScreen(screen.id, enabled: $0) }))
                }
                caption("Si aucun écran coché n’est branché, le salon s’affiche sur l’écran du Mac.")
            }
            Section("Démarrage") {
                Toggle("Ouvrir Face B à la connexion", isOn: Binding(
                    get: { model.settings.launchAtLogin },
                    set: { model.setLaunchAtLogin($0) }))
                if let message = model.loginMessage {
                    Text(message).font(.callout).foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 440, height: 760)
        .onAppear { model.refreshScreens() }
        .onReceive(NotificationCenter.default.publisher(
            for: NSApplication.didChangeScreenParametersNotification)
        ) { _ in model.refreshScreens() }
    }

    @ViewBuilder private var lyrics: some View {
        switch model.lyrics {
        case .idle, .found: EmptyView()
        case .searching: caption("Recherche des paroles…")
        case .missing: caption("Pas de paroles synchronisées pour ce morceau.")
        case .unreachable: caption("lrclib.net ne répond pas. Nouvel essai dans une minute.")
        }
        LyricsPlacePicker(place: binding(\.lyricsPlace))
        LabeledContent {
            Button("Replacer") { model.update { $0.lyricsPlaces[$0.framing] = nil } }
                .disabled(model.settings.lyricsPlaces[model.settings.framing] == nil)
        } label: {
            caption("Glissez le bloc pour placer les paroles. Chaque cadrage garde sa position.")
        }
    }

    @ViewBuilder private var realistic: some View {
        switch model.realistic {
        case .ready:
            if model.settings.transparentBackground { caption("Indisponible avec le fond transparent.") }
        case .available:
            LabeledContent("Ce cadrage de votre décor s’affiche en 3D simple.") {
                Button("Calculer") { model.delegate?.shellComputeRoom(true) }
            }
            caption("Blender calcule les images sur ce Mac, en arrière-plan. "
                + "Comptez de 10 à 40 minutes selon le Mac. Le bureau change tout seul à la fin.")
        case .needsBlender:
            caption("Ce cadrage de votre décor s’affiche en 3D simple. Pour le rendu réaliste, installez Blender "
                + "(gratuit, blender.org), puis rouvrez cette fenêtre.")
        case .computing(let progress):
            LabeledContent {
                Button("Arrêter") { model.delegate?.shellComputeRoom(false) }
            } label: {
                ProgressView(value: progress) {
                    Text("Calcul de votre décor : \(Int(progress * 100)) %").monospacedDigit()
                }
            }
        case .failed(let message):
            LabeledContent {
                Button("Réessayer") { model.delegate?.shellComputeRoom(true) }
            } label: {
                Text(message).font(.callout).foregroundStyle(.red).textSelection(.enabled)
            }
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary)
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<AppSettings, Value>) -> Binding<Value> {
        Binding(
            get: { model.settings[keyPath: keyPath] },
            set: { value in model.update { $0[keyPath: keyPath] = value } })
    }
}

@MainActor
public final class SettingsWindowController {
    private let model: SettingsModel
    private var window: NSWindow?

    public init(model: SettingsModel) {
        self.model = model
    }

    public func show() {
        let window = self.window ?? makeWindow()
        self.window = window
        model.refreshScreens()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model)))
        window.title = "Réglages de Face B"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }
}
