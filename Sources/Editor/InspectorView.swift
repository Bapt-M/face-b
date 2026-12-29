import FaceBCore
import ImageIO
import RoomKit
import SwiftUI

struct InspectorView: View {
    let model: EditorModel
    let choosePhoto: (UUID) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let object = model.selected {
                    details(object)
                } else {
                    contents
                    if !frames.isEmpty {
                        Divider()
                        images
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func details(_ object: PlacedObject) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(model.name(of: object)).font(.title3.weight(.semibold))
            Text("Posé sur : \(EditorCatalog.title(of: object.support).lowercased())")
                .foregroundStyle(.secondary)
            if model.isMissing(object.assetID) {
                Label("Fichier introuvable", systemImage: "exclamationmark.triangle")
            }
        }
        if model.isFrame(object) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Image du cadre").font(.headline)
                image(of: object)
            }
        }
        if object.support != .wall {
            adjustment(
                "Rotation", value: "\(Int((object.rotationY * 180 / .pi).rounded())) °",
                binding: Binding(
                    get: { Double(object.rotationY * 180 / .pi) },
                    set: { model.setRotation(object.id, degrees: Float($0.rounded())) }),
                range: -180...180)
        }
        // Logarithmic, so that the normal size is in the middle of the travel.
        adjustment(
            "Taille", value: "\(Int((object.scale * 100).rounded())) %",
            binding: Binding(
                get: { log2(Double(object.scale)) },
                set: { model.setScale(object.id, Float(pow(2, $0))) }),
            range: log2(Double(Placement.scaleLimits.lowerBound))...log2(Double(Placement.scaleLimits.upperBound)))
        HStack {
            Button("Désélectionner") { model.selection = nil }
            Spacer()
            if model.canRemove(object.id) {
                Button("Supprimer", role: .destructive) { model.remove(object.id) }
            }
        }
        if !model.canRemove(object.id) {
            Text("Cet élément fait partie de Face B : il peut être déplacé, mais pas supprimé.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        VStack(alignment: .leading, spacing: 4) {
            Text("Au clavier").font(.headline)
            shortcut("← → ↑ ↓", "déplacer (⇧ : plus vite)")
            if object.support != .wall { shortcut("R, ⇧R", "tourner") }
            shortcut("+  −", "agrandir, réduire")
            if model.canRemove(object.id) { shortcut("⌫", "supprimer") }
        }
    }

    private func adjustment(
        _ title: String, value: String, binding: Binding<Double>, range: ClosedRange<Double>
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(value).monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: binding, in: range) {
                Text(title)
            } onEditingChanged: { editing in
                if editing { model.beginGesture() } else { model.endGesture() }
            }
            .labelsHidden()
        }
    }

    private func shortcut(_ keys: String, _ action: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(keys).font(.callout).frame(width: 74, alignment: .leading)
            Text(action).font(.callout).foregroundStyle(.secondary)
        }
    }

    private var contents: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Dans la pièce").font(.title3.weight(.semibold))
            Text("Cliquez sur un objet, puis faites-le glisser. Glissez dans le vide pour tourner autour de la pièce, "
                + "faites défiler pour zoomer.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.bottom, 8)
            ForEach(model.layout.objects) { object in
                Button {
                    model.selection = object.id
                } label: {
                    HStack {
                        Text(model.name(of: object)).lineLimit(1)
                        Spacer()
                        if model.isMissing(object.assetID) {
                            Image(systemName: "exclamationmark.triangle")
                                .help("Fichier introuvable")
                        }
                    }
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var frames: [PlacedObject] { model.layout.objects.filter(model.isFrame) }

    private var images: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Images des cadres").font(.headline)
                Text("Chaque cadre a sa propre image.").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(frames) { frame in
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.name(of: frame)).lineLimit(1)
                    image(of: frame)
                }
            }
        }
    }

    private func image(of frame: PlacedObject) -> some View {
        HStack(spacing: 10) {
            FrameThumbnail(path: frame.photoPath)
            VStack(alignment: .leading, spacing: 6) {
                Button("Choisir une image…") { choosePhoto(frame.id) }
                    .accessibilityLabel("Choisir une image pour \(model.name(of: frame))")
                if frame.photoPath != nil {
                    Button("Retirer l'image") { model.clearPhoto(of: frame.id) }
                        .accessibilityLabel("Retirer l'image de \(model.name(of: frame))")
                }
            }
        }
    }
}

/// The image of a frame, small.
private struct FrameThumbnail: View {
    let path: String?
    @State private var image: CGImage?

    var body: some View {
        RoundedRectangle(cornerRadius: 4)
            .fill(.quaternary)
            .overlay {
                if let image {
                    Image(decorative: image, scale: 1).resizable().scaledToFill()
                } else {
                    Image(systemName: "photo").foregroundStyle(.secondary)
                }
            }
            .frame(width: 56, height: 56)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .accessibilityHidden(true)
            .task(id: path) {
                guard let path else { return image = nil }
                image = await Self.read(path)
            }
    }

    private nonisolated static func read(_ path: String) async -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(
            source, 0,
            [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 160,
            ] as CFDictionary)
    }
}
