import FaceBCore
import SwiftUI

struct ImportSheet: View {
    let model: EditorModel
    let pending: PendingImport
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var support = Support.floor
    @State private var isWorking = false
    @State private var problem: String?

    init(model: EditorModel, pending: PendingImport) {
        self.model = model
        self.pending = pending
        _name = State(initialValue: pending.url.deletingPathExtension().lastPathComponent)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Importer un modèle").font(.headline)
            Text(pending.url.lastPathComponent).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            Form {
                TextField("Nom", text: $name)
                Picker("Posé sur", selection: $support) {
                    ForEach(Support.allCases, id: \.self) { Text(EditorCatalog.title(of: $0)).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if isWorking { ProgressView().controlSize(.small) }
                Spacer()
                Button("Annuler", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(isWorking)
                Button("Importer") {
                    isWorking = true
                    problem = nil
                    Task {
                        do {
                            try await model.importModel(pending.url, name: name, support: support)
                            dismiss()
                        } catch {
                            problem = error.localizedDescription
                        }
                        isWorking = false
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(isWorking)
            }
        }
        .padding(20)
        .frame(width: 380)
    }
}
