import Foundation
import NowPlaying
import Testing

@Test func nowPlayingResourcesAreBundled() {
    #expect(FileManager.default.fileExists(atPath: NowPlayingResources.directory.path))
}
