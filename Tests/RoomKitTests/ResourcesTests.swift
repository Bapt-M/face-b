import Foundation
import RoomKit
import Testing

@Test func roomKitResourcesAreBundled() {
    #expect(FileManager.default.fileExists(atPath: RoomKitResources.directory.path))
}
