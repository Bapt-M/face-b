import CoreGraphics
import FaceBCore
import Foundation
import RoomKit
import simd
import Testing

@testable import Editor

@MainActor
@Suite(.serialized)
struct EditorModelTests {
    private static let view = CGSize(width: 900, height: 640)

    private final class Folder {
        let url: URL = {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("faceb-editor-\(UUID())")
            try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }()
        deinit { try? FileManager.default.removeItem(at: url) }
    }

    private func editor(
        _ folder: Folder, saveDelay: Duration = .milliseconds(500),
        onChange: @escaping @MainActor (RoomLayout, [AssetDescriptor]) -> Void = { _, _ in }
    ) async -> EditorModel {
        let scene = RoomScene(catalog: [], layout: RoomLayout())
        let model = EditorModel(
            scene: scene, store: LayoutStore(directory: folder.url), directory: folder.url, saveDelay: saveDelay,
            onChange: onChange)
        await scene.waitUntilLoaded()
        return model
    }

    private func object(_ asset: String, _ model: EditorModel) throws -> PlacedObject {
        try #require(model.layout.objects.first { $0.assetID == asset })
    }

    private var sample: URL { RoomKitResources.directory.appendingPathComponent("ceramic_vase_01.usdz") }

    private func source(_ folder: Folder, _ name: String = "vase.usdz") throws -> URL {
        let url = folder.url.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: sample, to: url)
        return url
    }

    @Test func startsFromTheDefaultRoomWithoutSaving() async throws {
        let folder = Folder()
        let model = await editor(folder)
        #expect(model.layout == RoomScene.defaultLayout())
        #expect(model.scene.layout == model.layout)
        #expect(!model.canUndo && !model.canRedo)
        model.flush()
        #expect(!FileManager.default.fileExists(atPath: folder.url.appendingPathComponent("layout.json").path))
    }

    @Test func restoresProtectedObjects() async throws {
        let folder = Folder()
        let bust = PlacedObject(assetID: "marble_bust_01", position: [0, 0.68, 0.3], support: .furniture)
        try LayoutStore(directory: folder.url).save(RoomLayout(objects: [bust]))
        let model = await editor(folder)
        #expect(RoomAssets.protectedIDs(in: .salon).isSubset(of: Set(model.layout.objects.map(\.assetID))))
        #expect(model.object(bust.id) == bust)
    }

    @Test func addRemoveUndoRedo() async throws {
        let model = await editor(Folder())
        let start = model.layout
        await model.add("vintage_oil_lamp")
        let added = try #require(model.selected)
        #expect(added.assetID == "vintage_oil_lamp")
        #expect(model.scene.layout == model.layout)
        model.remove(added.id)
        #expect(model.layout == start)
        #expect(model.selection == nil)
        model.undo()
        #expect(model.object(added.id) == added)
        model.undo()
        #expect(model.layout == start)
        #expect(!model.canUndo)
        model.redo()
        #expect(model.object(added.id) == added)
        model.redo()
        #expect(model.layout == start)
        model.undo()
        model.move(added.id, to: [0, added.position.y, 0.3])
        #expect(!model.canRedo)
    }

    @Test func addedObjectsStandOnTheirSupport() async throws {
        let model = await editor(Folder())
        let top = try #require(model.scene.supportTops.first)
        for item in model.shelves.flatMap(\.items) {
            await model.add(item.id)
            let added = try #require(model.selected)
            #expect(added.support == item.support)
            switch added.support {
            case .floor: #expect(added.position.y == 0 && added.position.z >= 0, "\(item.id)")
            case .wall: #expect(added.position.z == 0 && added.position.y > 0, "\(item.id)")
            case .furniture:
                if item.id != Placement.clampLampID {
                    #expect(model.scene.supportTops.contains { abs($0.height - added.position.y) < 0.001 }, "\(item.id)")
                } else {
                    #expect(abs(added.position.y - (top.height - 0.089)) < 0.002)
                }
            }
            model.remove(added.id)
        }
    }

    @Test func protectedObjectsAreNeverRemovedNorDuplicated() async throws {
        let model = await editor(Folder())
        let start = model.layout
        for object in start.objects where RoomAssets.protectedIDs(in: .salon).contains(object.assetID) {
            #expect(!model.canRemove(object.id))
            model.remove(object.id)
            model.selection = object.id
            model.removeSelection()
            await model.add(object.assetID)
        }
        #expect(model.layout == start)
        #expect(model.shelves.flatMap(\.items).allSatisfy { !RoomAssets.protectedIDs(in: .salon).contains($0.id) })
        let turntable = try object(RoomAssets.turntableID, model)
        model.move(turntable.id, to: turntable.position + [0.05, 0, 0])
        #expect(try object(RoomAssets.turntableID, model).position.x > turntable.position.x)
    }

    /// The constraints must accept the default room as it is.
    @Test func aTinyMoveDoesNotShiftTheDefaultRoom() async throws {
        let model = await editor(Folder())
        for object in model.layout.objects {
            model.move(object.id, to: object.position + [0.0001, 0.0001, 0])
            let now = try #require(model.object(object.id))
            #expect(simd_distance(now.position, object.position) < 0.003, "\(object.assetID) \(now.position - object.position)")
            model.undo()
        }
    }

    @Test func objectsStayOnTheirSupportAndInTheRoom() async throws {
        let model = await editor(Folder())
        let top = try #require(model.scene.supportTops.first)
        let turntable = try object(RoomAssets.turntableID, model)
        model.move(turntable.id, to: [40, 3, -12])
        let moved = try object(RoomAssets.turntableID, model)
        #expect(moved.position.y == top.height)
        #expect(Placement.distance([moved.position.x, moved.position.z], to: top) < 0.001)

        let plant = try object("potted_plant_01", model)
        for target: SIMD3<Float> in [[100, 5, -100], [-100, -5, 100]] {
            model.move(plant.id, to: target)
            let p = try object("potted_plant_01", model).position
            #expect(p.y == 0)
            #expect(abs(p.x) < Placement.halfWidth && p.z > 0 && p.z < Placement.depth)
        }

        let frame = try object("hanging_picture_frame_01", model)
        model.move(frame.id, to: [100, -100, 3])
        let p = try object("hanging_picture_frame_01", model).position
        #expect(p.z == 0 && p.x < Placement.halfWidth && p.y > 0 && p.y < Placement.height)
        model.setRotation(frame.id, degrees: 90)
        #expect(try object("hanging_picture_frame_01", model).rotationY == 0)
    }

    @Test func theCabinetCarriesWhatStandsOnIt() async throws {
        let model = await editor(Folder())
        let cabinet = try object(RoomAssets.cabinetID, model)
        let riders = model.layout.objects.filter { $0.support == .furniture }
        model.beginGesture()
        for x: Float in [0.1, 0.25, 0.4] { model.move(cabinet.id, to: cabinet.position + [x, 0, 0.2]) }
        model.endGesture()
        for rider in riders {
            let now = try #require(model.object(rider.id))
            #expect(simd_distance(now.position, rider.position + [0.4, 0, 0.2]) < 0.001, "\(rider.assetID)")
        }
        #expect(try object("potted_plant_01", model).position == RoomScene.defaultLayout().objects[9].position)
        model.undo()
        #expect(model.layout == RoomScene.defaultLayout())
        #expect(!model.canUndo)

        model.setRotation(cabinet.id, degrees: 90)
        let bust = try object("marble_bust_01", model)
        #expect(abs(bust.position.x) < 0.1)
        #expect(bust.position.z < cabinet.position.z)
    }

    @Test func removingFurnitureKeepsWhatStoodOnIt() async throws {
        let model = await editor(Folder())
        await model.add("side_table_01")
        let table = try #require(model.selected)
        await model.scene.waitUntilLoaded()
        let top = try #require(model.scene.supportTops.first { $0.id == table.id })
        let bust = try object("marble_bust_01", model)
        model.move(bust.id, to: [table.position.x, top.height, table.position.z])
        #expect(try object("marble_bust_01", model).position.y == top.height)
        model.remove(table.id)
        #expect(abs(try object("marble_bust_01", model).position.y - bust.position.y) < 0.002)
    }

    @Test func scaleIsLimited() async throws {
        let model = await editor(Folder())
        let bust = try object("marble_bust_01", model)
        model.setScale(bust.id, 100)
        #expect(try object("marble_bust_01", model).scale == 3)
        model.setScale(bust.id, 0)
        #expect(try object("marble_bust_01", model).scale == 0.25)
        model.setScale(bust.id, .nan)
        #expect(try object("marble_bust_01", model).scale == 0.25)
        model.selection = bust.id
        for _ in 0..<80 { model.scaleSelection(by: 1.05) }
        #expect(try object("marble_bust_01", model).scale == 3)
    }

    @Test func repeatedKeysUndoTogether() async throws {
        let model = await editor(Folder())
        let plant = try object("potted_plant_01", model)
        model.selection = plant.id
        for _ in 0..<5 { model.nudge(right: 0.02, away: 0) }
        #expect(abs(try object("potted_plant_01", model).position.x - plant.position.x - 0.1) < 0.001)
        model.nudge(right: 0, away: 0.1)
        #expect(try object("potted_plant_01", model).position.z < plant.position.z)
        model.undo()
        #expect(try object("potted_plant_01", model) == plant)
        model.rotateSelection(by: 15)
        #expect(abs(try object("potted_plant_01", model).rotationY - plant.rotationY - .pi / 12) < 0.001)
    }

    @Test func draggingFollowsThePointer() async throws {
        let model = await editor(Folder())
        let plant = try object("potted_plant_01", model)
        let start = try #require(model.scene.screenPoint(of: plant.position, viewSize: Self.view))
        model.beginDrag(plant.id, at: start, viewSize: Self.view)
        model.drag(to: CGPoint(x: start.x + 40, y: start.y), viewSize: Self.view)
        model.drag(to: CGPoint(x: start.x + 80, y: start.y), viewSize: Self.view)
        model.endGesture()
        let moved = try object("potted_plant_01", model)
        #expect(moved.position.x > plant.position.x + 0.1 && moved.position.y == 0)
        model.undo()
        #expect(model.layout == RoomScene.defaultLayout() && !model.canUndo)
    }

    @Test func savesAfterADelayAndReportsChangesAtOnce() async throws {
        let folder = Folder()
        var reported: [RoomLayout] = []
        let model = await editor(folder) { layout, _ in reported.append(layout) }
        let store = LayoutStore(directory: folder.url)
        let bust = try object("marble_bust_01", model)
        model.move(bust.id, to: bust.position - [0.1, 0, 0])
        #expect(reported.last == model.layout)
        #expect(store.load().objects.isEmpty)
        try await Task.sleep(for: .milliseconds(1200))
        #expect(store.load() == model.layout)
        model.undo()
        model.flush()
        #expect(store.load() == model.layout)
    }

    @Test func lookingAroundIsOnlySavedOnRequest() async throws {
        let model = await editor(Folder())
        model.orbit(by: CGSize(width: 120, height: 30), viewSize: Self.view)
        model.zoom(by: 1.3, viewSize: Self.view)
        let seen = try #require(model.orbitCamera)
        #expect(model.layout.customCamera == nil && model.scene.layout.customCamera == seen)
        #expect(seen.position.y > 0 && seen.position.z > 0)
        model.keepView()
        #expect(model.layout.customCamera == seen && model.orbitCamera == nil)
        model.useDefaultFraming()
        #expect(model.layout.customCamera == nil && model.scene.layout.customCamera == nil)
        model.undo()
        #expect(model.layout.customCamera == seen)
    }

    @Test func resetAndPhoto() async throws {
        let folder = Folder()
        let model = await editor(folder)
        let picture = RoomKitResources.directory.appendingPathComponent("textures")
        let name = try #require(try FileManager.default.contentsOfDirectory(atPath: picture.path).sorted().first)
        let frame = try object("hanging_picture_frame_01", model).id
        func path() -> String? { model.layout.objects.first { $0.id == frame }?.photoPath }
        await model.add("hanging_picture_frame_02")
        let other = try object("hanging_picture_frame_02", model).id
        model.setPhoto(picture.appendingPathComponent(name), for: frame)
        let chosen = try #require(path())
        #expect(try object("hanging_picture_frame_02", model).photoPath == nil)
        model.setPhoto(picture.appendingPathComponent(name), for: other)
        #expect(path() == chosen)
        #expect(try object("hanging_picture_frame_02", model).photoPath != nil)
        model.undo()
        #expect(try object("hanging_picture_frame_02", model).photoPath == nil)
        #expect(chosen.hasPrefix(folder.url.path))
        model.remove(try object("marble_bust_01", model).id)
        model.resetDecor()
        #expect(model.layout.objects.map(\.id) == RoomScene.defaultLayout().objects.map(\.id))
        #expect(path() == chosen)
        model.setPhoto(sample, for: frame)
        #expect(model.errorMessage != nil && path() == chosen)
        model.clearPhoto(of: frame)
        #expect(model.layout.objects == RoomScene.defaultLayout().objects)
    }

    private func refusal(_ model: EditorModel, _ url: URL) async -> ImportError? {
        do {
            try await model.importModel(url, name: "x", support: .floor)
            return nil
        } catch {
            return error as? ImportError
        }
    }

    @Test func refusesBadImports() async throws {
        let folder = Folder()
        let model = await editor(folder)
        let start = model.layout, catalog = model.catalog
        let manager = FileManager.default

        let wrong = folder.url.appendingPathComponent("note.txt")
        try Data("bonjour".utf8).write(to: wrong)
        #expect(await refusal(model, wrong) == .notUSDZ)

        let broken = folder.url.appendingPathComponent("broken.usdz")
        try Data((0..<4096).map { UInt8(truncatingIfNeeded: $0 &* 31) }).write(to: broken)
        #expect(await refusal(model, broken) == .unreadable)

        let big = folder.url.appendingPathComponent("big.usdz")
        #expect(manager.createFile(atPath: big.path, contents: nil))
        let handle = try FileHandle(forWritingTo: big)
        try handle.truncate(atOffset: UInt64(ImportLibrary.sizeLimit) + 1)
        try handle.close()
        #expect(await refusal(model, big) == .tooLarge)

        let link = folder.url.appendingPathComponent("link.usdz")
        try manager.createSymbolicLink(at: link, withDestinationURL: sample)
        #expect(await refusal(model, link) == .notRegularFile)

        let directory = folder.url.appendingPathComponent("folder.usdz")
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        #expect(await refusal(model, directory) == .notRegularFile)

        #expect(model.layout == start && model.catalog == catalog)
        let copies = (try? manager.contentsOfDirectory(atPath: folder.url.appendingPathComponent("imports").path)) ?? []
        #expect(copies.isEmpty)
        for error: ImportError in [.notUSDZ, .notRegularFile, .tooLarge, .unreadable, .copyFailed] {
            #expect(error.localizedDescription.hasPrefix("C") || error.localizedDescription.hasPrefix("L"))
        }
    }

    @Test func importsSurviveARelaunchAndMissingFiles() async throws {
        let folder = Folder()
        let first = try source(folder, "a/vase.usdz"), second = try source(folder, "b/vase.usdz")
        var catalogues: [[AssetDescriptor]] = []
        let model = await editor(folder) { _, catalog in catalogues.append(catalog) }
        try await model.importModel(first, name: "", support: .furniture)
        try await model.importModel(second, name: "", support: .wall)

        let imported = EditorCatalog.descriptors(directory: folder.url).filter { $0.category == "import" }
        #expect(imported.count == 2)
        #expect(imported.map(\.name) == ["vase", "vase"])
        #expect(Set(imported.map(\.id)).count == 2 && Set(imported.map(\.file)).count == 2)
        #expect(imported.allSatisfy { $0.file.hasPrefix(folder.url.path) })
        #expect(imported.map(\.support) == [.furniture, .wall])
        #expect(catalogues.last == model.catalog)
        model.flush()

        let again = await editor(folder)
        #expect(again.layout == model.layout)
        let placed = try object(imported[0].id, again)
        #expect(again.scene.bounds(of: placed.id) != nil)

        // The loaded model may still be cached; only the absence of a crash and the warning matter.
        for descriptor in imported { try FileManager.default.removeItem(atPath: descriptor.file) }
        let without = await editor(folder)
        #expect(without.isMissing(imported[0].id))
        without.selection = placed.id
        without.nudge(right: 0.02, away: 0)
        without.setScale(placed.id, 2)
        await without.add(imported[0].id)
        without.remove(placed.id)
        #expect(without.object(placed.id) == nil)
        _ = try await without.scene.snapshot(size: CGSize(width: 320, height: 200))
    }
}
