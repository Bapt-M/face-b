import Observation
import RoomKit
import SwiftUI

/// The room of one screen. It can be replaced while its window stays.
@MainActor @Observable
final class RoomHost {
    var room: any DesktopRoom

    init(_ room: any DesktopRoom) { self.room = room }
}

struct RoomHostView: View {
    let host: RoomHost

    var body: some View {
        if let room = host.room as? RealisticRoom {
            RealisticView(room: room).id(ObjectIdentifier(room))
        } else if let scene = host.room as? RoomScene {
            RoomView(scene: scene).id(ObjectIdentifier(scene))
        }
    }
}
