import FaceBCore
import SwiftUI

struct LyricsDisplay: Equatable {
    var lyrics: Lyrics
    var state: PlaybackState
    var place: LyricsPlace
    /// Light words, for a dark wall.
    var isLight: Bool

    func index(at date: Date) -> Int? { lyrics.index(at: state.position(at: date)) }
}

/// The line being sung on the wall, between the ones before and after.
struct LyricsOverlay: View {
    let display: LyricsDisplay
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let now = Date()
            // Redrawn when the line changes, and never in between.
            TimelineView(.explicit([now] + display.lyrics.changes(in: display.state, after: now))) { context in
                lines(around: display.index(at: context.date), width: size.width * LyricsPlace.width)
            }
            .frame(width: size.width * LyricsPlace.width, height: size.height * LyricsPlace.height)
            .position(x: size.width * display.place.x, y: size.height * display.place.y)
        }
        .allowsHitTesting(false)
    }

    /// The current line, and the closest ones with words on both sides.
    private func shown(around current: Int) -> [Int] {
        let all = display.lyrics.lines
        let next = all.indices.first { $0 > current && !all[$0].text.isEmpty }
        // Silence until the end of the track.
        if next == nil, current >= 0, all[current].text.isEmpty { return [] }
        let previous = all.indices.last { $0 < current && !all[$0].text.isEmpty }
        return [previous, current < 0 ? nil : current, next].compactMap { $0 }
    }

    private func lines(around index: Int?, width: CGFloat) -> some View {
        let all = display.lyrics.lines
        let current = index ?? -1
        return VStack(alignment: .leading, spacing: width * 0.028) {
            ForEach(shown(around: current), id: \.self) { i in
                let isCurrent = i == current
                Text(all[i].text.isEmpty ? "♪" : all[i].text)
                    .font(.system(size: width * 0.066, weight: .semibold, design: .serif))
                    .scaleEffect(isCurrent ? 1 : 0.78, anchor: .leading)
                    .opacity(isCurrent ? 1 : i < current ? 0.5 : 0.68)
                    .lineLimit(isCurrent ? 3 : 2)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .foregroundStyle(display.isLight ? Color(red: 1, green: 0.94, blue: 0.84) : Color(red: 0.16, green: 0.1, blue: 0.06))
        .shadow(color: display.isLight ? .black.opacity(0.6) : .white.opacity(0.35), radius: width * 0.004)
        .shadow(color: display.isLight ? .black.opacity(0.45) : .white.opacity(0.35), radius: width * 0.025)
        .animation(reducesMotion ? nil : .smooth(duration: 0.5), value: current)
        .animation(.easeInOut(duration: 1), value: display.isLight)
    }
}
