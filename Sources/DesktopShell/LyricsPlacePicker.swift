import AppKit
import FaceBCore
import SwiftUI

/// A small screen on which the block of lyrics can be dragged, or moved with the arrow keys.
struct LyricsPlacePicker: View {
    @Binding var place: LyricsPlace
    /// Where the block was when the drag began.
    @State private var start: LyricsPlace?
    @FocusState private var isFocused: Bool

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 8).fill(.quaternary)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach([0.55, 0.85, 0.65], id: \.self) { width in
                        Capsule()
                            .fill(width == 0.85 ? Color.primary : .secondary.opacity(0.5))
                            .frame(width: size.width * LyricsPlace.width * width, height: 4)
                    }
                }
                .frame(width: size.width * LyricsPlace.width, height: size.height * LyricsPlace.height)
                .background(.background, in: RoundedRectangle(cornerRadius: 5))
                .overlay {
                    RoundedRectangle(cornerRadius: 5)
                        .strokeBorder(isFocused ? Color.accentColor : .secondary.opacity(0.5), lineWidth: isFocused ? 2 : 1)
                }
                .contentShape(Rectangle())
                .position(x: size.width * place.x, y: size.height * place.y)
                .gesture(DragGesture(minimumDistance: 1).onChanged { drag in
                    let from = start ?? place
                    start = from
                    move(to: from.x + drag.translation.width / size.width, from.y + drag.translation.height / size.height)
                }.onEnded { _ in start = nil })
            }
        }
        .aspectRatio(ratio, contentMode: .fit)
        .frame(maxWidth: 300)
        .frame(maxWidth: .infinity)
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onMoveCommand { direction in
            switch direction {
            case .left: move(to: place.x - 0.01, place.y)
            case .right: move(to: place.x + 0.01, place.y)
            case .up: move(to: place.x, place.y - 0.01)
            case .down: move(to: place.x, place.y + 0.01)
            @unknown default: break
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Position des paroles")
        .accessibilityValue("\(Int((place.x * 100).rounded())) % depuis la gauche, \(Int((place.y * 100).rounded())) % depuis le haut")
        .accessibilityHint("Utilisez les flèches du clavier")
    }

    private var ratio: CGFloat {
        guard let size = NSScreen.main?.frame.size, size.height > 0 else { return 1.6 }
        return size.width / size.height
    }

    /// In steps of half a percent: every change is saved.
    private func move(to x: Double, _ y: Double) {
        let moved = LyricsPlace(x: (x * 200).rounded() / 200, y: (y * 200).rounded() / 200)
        if moved != place { place = moved }
    }
}
