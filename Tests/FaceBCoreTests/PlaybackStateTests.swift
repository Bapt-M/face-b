import FaceBCore
import Foundation
import Testing

@Suite struct PlaybackStateTests {
    let start = Date(timeIntervalSinceReferenceDate: 1_000)

    func state(playing: Bool, elapsed: TimeInterval, rate: Double = 1, duration: TimeInterval? = 100) -> PlaybackState {
        let track = Track(id: "1", title: "T", artist: "A", album: "B", duration: duration, artwork: nil, sourceBundleID: "x")
        return PlaybackState(track: track, isPlaying: playing, elapsed: elapsed, timestamp: start, rate: rate)
    }

    @Test func advancesWhilePlaying() {
        #expect(state(playing: true, elapsed: 10).position(at: start + 5) == 15)
        #expect(state(playing: true, elapsed: 10, rate: 2).position(at: start + 5) == 20)
    }

    @Test func frozenWhenPaused() {
        #expect(state(playing: false, elapsed: 10).position(at: start + 50) == 10)
    }

    @Test func clampedToTrackBounds() {
        #expect(state(playing: true, elapsed: 90).position(at: start + 60) == 100)
        #expect(state(playing: true, elapsed: 2).position(at: start - 30) == 0)
        #expect(state(playing: false, elapsed: 150).position(at: start) == 100)
        #expect(state(playing: false, elapsed: -5).position(at: start) == 0)
    }

    @Test func unknownDurationHasNoUpperBound() {
        #expect(state(playing: true, elapsed: 90, duration: nil).position(at: start + 60) == 150)
    }
}
