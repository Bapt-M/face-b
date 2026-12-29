import FaceBCore
import SwiftUI

struct CatalogueView: View {
    let model: EditorModel
    let thumbnails: Thumbnails
    let chooseImport: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(model.shelves, id: \.category) { shelf in
                        Text(EditorCatalog.title(ofCategory: shelf.category))
                            .font(.headline)
                            .padding(.top, 12)
                            .padding(.bottom, 2)
                            .padding(.horizontal, 6)
                        ForEach(shelf.items) { item in
                            CatalogueRow(
                                item: item, image: thumbnails.images[item.id], isMissing: model.isMissing(item.id)
                            ) {
                                Task { await model.add(item.id) }
                            }
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 12)
            }
            Divider()
            Button("Importer un modèle USDZ…", action: chooseImport)
                .padding(10)
        }
    }
}

private struct CatalogueRow: View {
    let item: AssetDescriptor
    let image: CGImage?
    let isMissing: Bool
    let add: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: add) {
            HStack(spacing: 10) {
                Group {
                    if let image {
                        Image(decorative: image, scale: 3).resizable().scaledToFit()
                    } else {
                        Image(systemName: isMissing ? "questionmark" : "cube")
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 48, height: 48)
                .background(Color(white: 0.5).opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.name)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if isMissing {
                        Text("Fichier introuvable").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "plus")
                    .foregroundStyle(.secondary)
                    .opacity(isHovered ? 1 : 0)
            }
            .padding(4)
            .contentShape(Rectangle())
            .background(isHovered ? Color.primary.opacity(0.07) : .clear, in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .disabled(isMissing)
        .onHover { isHovered = $0 }
        .help("Ajouter à la pièce")
        .accessibilityLabel("Ajouter \(item.name)")
    }
}
