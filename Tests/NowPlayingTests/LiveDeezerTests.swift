import Foundation
import Testing
@testable import NowPlaying

/// Reads the queue of this Mac. Only runs on request, and prints no title.
@Test(.enabled(if: ProcessInfo.processInfo.environment["LIVE_DEEZER"] != nil))
func liveDeezerQueue() throws {
    let start = Date()
    let queue = try #require(DeezerQueue.read())
    print("LIVE", queue.trackIDs.count, "tracks, position", queue.position, "in", Date().timeIntervalSince(start), "s")
}
