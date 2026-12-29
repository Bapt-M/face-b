import AppKit
import FaceBCore
import RoomKit
import SwiftUI
import UniformTypeIdentifiers

/// Content of the window that arranges the room. All text is in French.
public struct EditorView: View {
    @StateObject private var holder: Holder
    @State private var thumbnails = Thumbnails()
    @State private var pendingImport: PendingImport?
    @State private var confirmsReset = false
    private let onClose: () -> Void

    /// `scene` must belong to the editor alone. `onChange` is called at once on every change of the layout or of
    /// the catalogue, so that other scenes can follow.
    public init(
        scene: RoomScene, store: LayoutStore, directory: URL = defaultStorageDirectory,
        onChange: @escaping @MainActor (RoomLayout, [AssetDescriptor]) -> Void = { _, _ in },
        onClose: @escaping () -> Void
    ) {
        // Built once, however often SwiftUI recreates the view: the model takes over the scene.
        _holder = StateObject(
            wrappedValue: Holder(
                EditorModel(scene: scene, store: store, directory: directory, onChange: onChange)))
        self.onClose = onClose
    }

    init(model: EditorModel, onClose: @escaping () -> Void) {
        _holder = StateObject(wrappedValue: Holder(model))
        self.onClose = onClose
    }

    private var model: EditorModel { holder.model }

    private final class Holder: ObservableObject {
        let model: EditorModel
        init(_ model: EditorModel) { self.model = model }
    }

    public var body: some View {
        VStack(spacing: 0) {
            bar
            Divider()
            HStack(spacing: 0) {
                CatalogueView(model: model, thumbnails: thumbnails, chooseImport: chooseImport)
                    .frame(width: 230)
                Divider()
                RoomCanvas(model: model)
                    .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .bottomTrailing) { viewButtons }
                Divider()
                InspectorView(model: model, choosePhoto: choosePhoto)
                    .frame(width: 260)
            }
        }
        .frame(minWidth: 960, minHeight: 560)
        .background(Color(nsColor: .windowBackgroundColor))
        .task(id: model.catalog) { await thumbnails.load(model.shelves.flatMap(\.items)) }
        .onDisappear { model.flush() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            model.flush()
        }
        .alert(
            "Un problème est survenu",
            isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
        .confirmationDialog("Revenir au décor par défaut ?", isPresented: $confirmsReset) {
            Button("Réinitialiser", role: .destructive) { model.resetDecor() }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Les objets et le point de vue reprennent leur place d'origine. L'image du cadre d'origine est conservée.")
        }
        .sheet(item: $pendingImport) { pending in
            ImportSheet(model: model, pending: pending)
        }
    }

    private var bar: some View {
        HStack(spacing: 8) {
            Button {
                model.undo()
            } label: {
                Label("Annuler", systemImage: "arrow.uturn.backward")
            }
            .keyboardShortcut("z", modifiers: .command)
            .disabled(!model.canUndo)
            .help("Annuler (⌘Z)")
            Button {
                model.redo()
            } label: {
                Label("Rétablir", systemImage: "arrow.uturn.forward")
            }
            .keyboardShortcut("z", modifiers: [.command, .shift])
            .disabled(!model.canRedo)
            .help("Rétablir (⇧⌘Z)")
            Spacer()
            Button("Réinitialiser le décor…") { confirmsReset = true }
            Button("Terminé") {
                model.flush()
                onClose()
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var viewButtons: some View {
        HStack(spacing: 8) {
            Button("Garder cette vue") { model.keepView() }
                .disabled(model.orbitCamera == nil)
                .help("Le bureau montrera la pièce sous cet angle")
            Button("Cadrage par défaut") { model.useDefaultFraming() }
                .disabled(model.orbitCamera == nil && model.layout.customCamera == nil)
        }
        .padding(8)
        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .padding(12)
    }

    private func chooseImport() {
        let panel = NSOpenPanel()
        panel.title = "Importer un modèle"
        panel.prompt = "Choisir"
        panel.allowedContentTypes = [.usdz]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        pendingImport = PendingImport(url: url)
    }

    private func choosePhoto(for id: UUID) {
        let panel = NSOpenPanel()
        panel.title = "Choisir l'image du cadre"
        panel.prompt = "Choisir"
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.setPhoto(url, for: id)
    }
}

struct PendingImport: Identifiable {
    let url: URL
    var id: URL { url }
}
