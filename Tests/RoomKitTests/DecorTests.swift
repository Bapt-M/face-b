import CoreGraphics
import FaceBCore
import Foundation
import RealityKit
import Testing
@testable import RoomKit

@MainActor
struct DecorTests {
    private let size = CGSize(width: 1600, height: 1000)

    private func desk() async -> RoomScene {
        let scene = RoomScene(catalog: RoomAssets.bundledCatalog(), layout: RoomScene.defaultLayout(.desk))
        await scene.waitUntilLoaded()
        return scene
    }

    @Test func everyObjectOfTheDeskIsShown() async {
        let scene = await desk()
        #expect(scene.objects.count == 7)
        #expect(scene.objects.values.allSatisfy { $0.content != nil })
        #expect(scene.supportSurfaces().contains { abs($0.surface.height - 0.74) < 0.002 })
    }

    @Test func nextTrackIsOnTopOfThePile() async throws {
        let scene = await desk()
        scene.framing = .near
        let next = try #require(scene.hotspotRect(.next, viewSize: size))
        let pile = try #require(scene.hotspotRect(.stack, viewSize: size))
        #expect(pile.insetBy(dx: -3, dy: -3).contains(next) && pile.width > next.width)
        #expect(scene.hotspotRect(.previous, viewSize: size) == nil)
        #expect(scene.hotspotRect(.current, viewSize: size) != nil)
    }

    @Test func emptyDeskIsFurnishedAsADesk() {
        let layout = RoomScene.resolved(RoomLayout(decor: .desk))
        #expect(layout.objects == RoomScene.defaultLayout(.desk).objects)
        #expect(RealisticPack.matches(layout))
    }

    @Test(arguments: Decor.allCases, CameraFraming.allCases)
    func everyViewShowsTheTurntable(decor: Decor, framing: CameraFraming) async throws {
        let scene = RoomScene(catalog: RoomAssets.bundledCatalog(), layout: RoomScene.defaultLayout(decor))
        await scene.waitUntilLoaded()
        scene.framing = framing
        for aspect in [1.33, 1.6, 1.78] {
            let view = CGSize(width: 1000 * aspect, height: 1000)
            let box = try #require(scene.hotspotRect(.turntable, viewSize: view))
            #expect(box.width > 60 && box.minX > 0 && box.maxX < view.width)
        }
    }
}
