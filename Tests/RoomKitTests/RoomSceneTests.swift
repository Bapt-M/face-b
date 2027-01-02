import CoreGraphics
import FaceBCore
import Foundation
import ImageIO
import Metal
import RealityKit
import Testing

@testable import RoomKit

@MainActor
@Suite(.serialized)
struct RoomSceneTests {
    private static let screens = [
        CGSize(width: 1440, height: 900), CGSize(width: 1920, height: 1080), CGSize(width: 3440, height: 1440),
        CGSize(width: 1080, height: 1920),
    ]

    private func scene(_ layout: RoomLayout = RoomScene.defaultLayout()) async -> RoomScene {
        let scene = RoomScene(catalog: RoomAssets.bundledCatalog(), layout: layout)
        await scene.waitUntilLoaded()
        return scene
    }

    private func id(_ asset: String, _ layout: RoomLayout = RoomScene.defaultLayout()) throws -> UUID {
        try #require(layout.objects.first { $0.assetID == asset }).id
    }

    private func track(_ name: String, artwork: Data? = nil) -> Track {
        Track(id: name, title: name, artist: "", album: "", duration: 200, artwork: artwork, sourceBundleID: "test")
    }

    // MARK: Default layout

    @Test func defaultLayoutOnlyUsesKnownAssets() {
        let layout = RoomScene.defaultLayout()
        let catalog = Dictionary(uniqueKeysWithValues: RoomAssets.bundledCatalog().map { ($0.id, $0) })
        #expect(Set(layout.objects.map(\.id)).count == layout.objects.count)
        for object in layout.objects where !RoomAssets.reservedIDs.contains(object.assetID) {
            #expect(catalog[object.assetID] != nil, "\(object.assetID)")
        }
        #expect(RoomAssets.protectedIDs(in: .salon).isSubset(of: Set(layout.objects.map(\.assetID))))
        #expect(RoomAssets.reservedIDs.isDisjoint(with: catalog.keys))
    }

    @Test func layoutWithoutObjectsResolvesToTheDefaultRoom() {
        let stored = RoomLayout(framePhotoPath: "/photo.jpg")
        let resolved = RoomScene.resolved(stored)
        #expect(resolved.objects.map(\.id) == RoomScene.defaultLayout().objects.map(\.id))
        #expect(resolved.framePhotoPath == nil)
        #expect(resolved.objects.filter { $0.photoPath == "/photo.jpg" }.map(\.assetID) == ["hanging_picture_frame_01"])
        let own = RoomLayout(objects: [PlacedObject(assetID: "x", position: .zero, support: .floor)])
        #expect(RoomScene.resolved(own) == own)
    }

    @Test func objectsRestOnTheCabinet() async throws {
        let scene = await scene()
        let top = try #require(scene.supportSurfaces().first { $0.id == (try? id(RoomAssets.cabinetID)) }).surface
        for object in scene.layout.objects where object.support == .furniture && object.assetID != "desk_lamp_arm_01" {
            #expect(abs(object.position.y - top.height) < 0.002, "\(object.assetID)")
            #expect(top.contains([object.position.x, object.position.z]), "\(object.assetID)")
        }
    }

    // MARK: Layout differences

    @Test func movingAnObjectKeepsEveryEntity() async throws {
        let scene = await scene()
        let before = scene.objects.mapValues { ($0.node, $0.content) }
        let bust = try id("marble_bust_01")
        var layout = scene.layout
        let index = try #require(layout.objects.firstIndex { $0.id == bust })
        layout.objects[index].position.x = 0.9
        layout.objects[index].rotationY = 1
        layout.objects[index].scale = 0.5
        scene.layout = layout

        #expect(scene.layout == layout)
        for (id, object) in scene.objects {
            #expect(object.node === before[id]?.0)
            #expect(object.content != nil && object.content === before[id]?.1)
        }
        let node = try #require(scene.objects[bust]).node
        #expect(node.position.x == 0.9)
        #expect(abs(node.scale.x - 0.5) < 1e-5)
        #expect(abs(node.orientation.angle - 1) < 1e-4)
    }

    @Test func addingAndRemovingObjects() async throws {
        let scene = await scene()
        let bust = try id("marble_bust_01"), node = try #require(scene.objects[bust]).node
        let kept = scene.objects[try id("potted_plant_01")]?.content
        let extra = PlacedObject(assetID: "marble_bust_01", position: [0.5, 0, 1], support: .floor)
        var layout = scene.layout
        layout.objects.removeAll { $0.id == bust }
        layout.objects.append(extra)
        scene.layout = layout
        await scene.waitUntilLoaded()

        #expect(scene.objects.count == layout.objects.count)
        #expect(scene.objects[bust] == nil && node.parent == nil)
        #expect(scene.objects[extra.id]?.content != nil)
        #expect(scene.objects[try id("potted_plant_01")]?.content === kept)
    }

    @Test func replacingTheAssetOfAnObjectReloadsIt() async throws {
        let scene = await scene()
        let plant = try id("potted_plant_01"), before = scene.objects[plant]?.content
        var layout = scene.layout
        let index = try #require(layout.objects.firstIndex { $0.id == plant })
        layout.objects[index].assetID = "marble_bust_01"
        scene.layout = layout
        await scene.waitUntilLoaded()
        let after = scene.objects[plant]?.content
        #expect(after != nil && after !== before)
    }

    // MARK: Missing files

    @Test func unknownAndBrokenAssetsAreSkipped() async throws {
        let broken = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).usdz")
        try Data("not a model".utf8).write(to: broken)
        defer { try? FileManager.default.removeItem(at: broken) }
        func descriptor(_ id: String, _ file: String) -> AssetDescriptor {
            AssetDescriptor(id: id, name: id, file: file, category: "import", support: .floor)
        }
        var layout = RoomScene.defaultLayout()
        layout.objects += ["unknown", "broken", "missing"].map {
            PlacedObject(assetID: $0, position: [0, 0, 1], support: .floor)
        }
        let scene = RoomScene(
            catalog: RoomAssets.bundledCatalog() + [
                descriptor("broken", broken.path), descriptor("missing", "/nowhere/model.usdz"),
            ], layout: layout)
        await scene.waitUntilLoaded()
        for object in layout.objects {
            let isBad = ["unknown", "broken", "missing"].contains(object.assetID)
            #expect((scene.objects[object.id]?.content == nil) == isBad, "\(object.assetID)")
            if isBad { #expect(scene.rect(of: object.id, viewSize: Self.screens[0]) == nil) }
        }
        scene.highlightedObject = layout.objects.last?.id
        scene.advance(by: 0.1)
    }

    @Test func importedModelAppearsWhenTheCatalogGrows() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).usdz")
        let bust = try #require(RoomAssets.bundledCatalog().first { $0.id == "marble_bust_01" })
        try FileManager.default.copyItem(at: RoomAssets.url(for: bust), to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let object = PlacedObject(assetID: "imported", position: [0, 0, 1], support: .floor)
        let scene = await scene(RoomLayout(objects: [object]))
        #expect(scene.objects[object.id]?.content == nil)
        scene.catalog.append(
            AssetDescriptor(
                id: "imported", name: "", file: file.path, category: "import", support: .floor, defaultScale: 2))
        await scene.waitUntilLoaded()
        #expect(scene.objects[object.id]?.content != nil)
        #expect(scene.objects[object.id]?.node.scale.x == 2)
    }

    @Test func missingPhotoFallsBackToThePrint() async throws {
        let frame = try id("hanging_picture_frame_01")
        let photo = try writePhoto()
        defer { try? FileManager.default.removeItem(at: photo) }
        var layout = RoomScene.defaultLayout()
        let index = try #require(layout.objects.firstIndex { $0.id == frame })
        let second = PlacedObject(
            assetID: "hanging_picture_frame_02", position: [1.2, 1.6, 0], support: .wall, photoPath: photo.path)
        layout.objects.append(second)
        layout.objects[index].photoPath = "/nowhere/photo.jpg"
        let scene = await scene(layout)
        #expect(scene.objects[frame]?.showsPhoto == false)
        #expect(scene.objects[frame]?.content != nil)
        layout.objects[index].photoPath = photo.path
        scene.layout = layout
        await scene.waitUntilLoaded()
        #expect(scene.objects[frame]?.showsPhoto == true)
        layout.objects[index].photoPath = nil
        scene.layout = layout
        await scene.waitUntilLoaded()
        #expect(scene.objects[frame]?.showsPhoto == false)
        #expect(scene.objects[second.id]?.showsPhoto == true)
    }

    /// Four times wider than tall: red on the left, then green, green, and blue on the right.
    private func writePhoto() throws -> URL {
        let context = Raster.context(width: 400, height: 100)
        for (x, color) in [(0, (1, 0, 0)), (100, (0, 1, 0)), (200, (0, 1, 0)), (300, (0, 0, 1))]
            as [(Int, (CGFloat, CGFloat, CGFloat))] {
            context.setFillColor(CGColor(srgbRed: color.0, green: color.1, blue: color.2, alpha: 1))
            context.fill(CGRect(x: x, y: 0, width: 100, height: 100))
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).png")
        let file = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(file, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(file))
        return url
    }

    @Test func photosAreCroppedAroundTheirCentre() throws {
        let url = try writePhoto()
        defer { try? FileManager.default.removeItem(at: url) }
        let source = CGImageSourceCreateWithURL(url as CFURL, nil)
        let image = try #require(RoomTextures.decode(source, longestSide: 400))
        let square = try #require(RoomTextures.filling(image, aspect: 1))
        #expect(square.width == square.height)
        for x in [4, square.width / 2, square.width - 5] {
            let pixel = try color(of: square, x, square.height / 2)
            #expect(pixel.y > 200 && pixel.x < 60 && pixel.z < 60)
        }
        #expect(RoomTextures.filling(image, aspect: .nan) == nil)
        #expect(RoomTextures.filling(image, aspect: 0) == nil)
    }

    // MARK: Views

    @Test func hotspotsAreInsideEveryView() async throws {
        let scene = await scene()
        // The closest view is filled by the turntable: what stands around may be cut.
        for framing in CameraFraming.allCases where framing != .near {
            scene.framing = framing
            for size in Self.screens {
                let view = CGRect(origin: .zero, size: size)
                for spot in Hotspot.allCases {
                    guard let rect = scene.hotspotRect(spot, viewSize: size) else {
                        #expect(spot == .lamp && framing == .close, "\(spot) \(framing) \(size)")
                        continue
                    }
                    #expect(view.contains(rect), "\(spot) \(framing) \(size)")
                    #expect(rect.width >= 20 && rect.height >= 20, "\(spot) \(framing) \(size) \(rect)")
                }
                let turntable = try #require(scene.hotspotRect(.turntable, viewSize: size))
                #expect(turntable.minY > size.height * 0.06, "\(framing) \(size)")
                // The television view has no room for the Dock: the front edge of the furniture is on the edge.
                #expect(turntable.maxY < size.height * (framing == .television ? 1 : 0.88), "\(framing) \(size)")
                #expect(turntable.minX > 1 && turntable.maxX < size.width - 1)
            }
        }
    }

    @Test func televisionViewHidesTheFrontOfTheFurniture() throws {
        for size in Self.screens {
            let aspect = Float(size.width / size.height)
            let camera = Framing.of(.television, aspect: aspect).camera(aspect: aspect)
            let left = try #require(camera.project([-1.22, 0.68, 0.561], size))
            let right = try #require(camera.project([1.22, 0.68, 0.561], size))
            #expect(abs(left.y - size.height) < 1 && abs(right.y - size.height) < 1, "\(size) \(left) \(right)")
            #expect(left.x > 0 && right.x < size.width)
            #expect(camera.position == [0, 1.3, 4.061] && abs(camera.forward.x) < 0.001)
        }
    }

    @Test func hotspotsWithoutAnObjectAreMissing() async {
        let scene = await scene(RoomLayout())
        for spot in Hotspot.allCases { #expect(scene.hotspotRect(spot, viewSize: Self.screens[0]) == nil) }
        #expect(scene.object(at: CGPoint(x: 700, y: 500), viewSize: Self.screens[0]) == nil)
        #expect(scene.hotspotRect(.lamp, viewSize: .zero) == nil)
    }

    @Test func pickingFindsTheObjectUnderThePoint() async throws {
        let scene = await scene()
        let size = Self.screens[0]
        for asset in [
            RoomAssets.turntableID, RoomAssets.currentSleeveID, RoomAssets.nextSleeveID, "hanging_picture_frame_01",
            RoomAssets.cabinetID,
        ] {
            let id = try id(asset), rect = try #require(scene.rect(of: id, viewSize: size))
            let y = asset == RoomAssets.cabinetID ? rect.minY + rect.height * 0.6 : rect.midY
            #expect(scene.object(at: CGPoint(x: rect.midX - rect.width * 0.1, y: y), viewSize: size) == id, "\(asset)")
        }
        #expect(scene.object(at: CGPoint(x: size.width / 2, y: 4), viewSize: size) == nil)
    }

    @Test func viewPointsLandOnTheRoom() async throws {
        let scene = await scene()
        let size = Self.screens[1], camera = scene.roomCamera(aspect: Float(size.width / size.height))
        let targets: [(SIMD3<Float>, Support)] = [
            ([0.4, 0, 1.0], .floor), ([-0.5, 1.6, 0], .wall), ([0.2, 0.68, 0.45], .furniture),
        ]
        for (target, support) in targets {
            let point = try #require(camera.project(target, size))
            let found = try #require(scene.position(at: point, viewSize: size, on: support))
            #expect(length(found - target) < 0.003, "\(support) \(found)")
            let ray = scene.ray(at: point, viewSize: size)
            #expect(length(ray.origin + ray.direction * length(target - ray.origin) - target) < 0.003)
        }
        let onTop = try #require(camera.project(targets[2].0, size))
        #expect(scene.position(at: onTop, viewSize: size, on: .furniture, excluding: try id(RoomAssets.cabinetID)) == nil)
        #expect(scene.position(at: CGPoint(x: 900, y: 10), viewSize: size, on: .floor) == nil)
    }

    @Test func customCameraOverridesTheFraming() async throws {
        let scene = await scene()
        let size = Self.screens[0], pose = CameraPose(position: [0, 1.4, 2], target: [0, 1, 0], fieldOfView: 40)
        let preset = scene.roomCamera(aspect: 1.6)
        scene.setCamera(pose)
        #expect(scene.layout.customCamera == pose)
        for framing in CameraFraming.allCases {
            scene.framing = framing
            scene.poseCamera(aspect: 1.6)
            #expect(scene.camera.position == pose.position)
            #expect(scene.camera.camera.fieldOfViewInDegrees == 40)
        }
        let centre = scene.ray(at: CGPoint(x: size.width / 2, y: size.height / 2), viewSize: size)
        #expect(length(centre.direction - normalize(pose.target - pose.position)) < 1e-4)
        scene.framing = .wide
        scene.setCamera(nil)
        #expect(scene.roomCamera(aspect: 1.6) == preset)

        // Taking control of the camera does not make the picture jump.
        let taken = scene.cameraPose(viewSize: size)
        scene.setCamera(taken)
        #expect(length(scene.roomCamera(aspect: 1.6).forward - preset.forward) < 1e-4)
        #expect(length(scene.roomCamera(aspect: 1.6).position - preset.position) < 1e-4)
    }

    // MARK: Player and time

    @Test func recentStackSkipsThePreviousTrack() async throws {
        let scene = await scene()
        scene.apply(state: PlaybackState(track: track("now")), history: (0..<3).map { track("\($0)") })
        await scene.waitUntilLoaded()
        let stack = try #require(scene.objects[try id(RoomAssets.recentStackID)]?.content as? SleeveStand)
        #expect(stack.sleeves.map(\.isEnabled) == [true, true, false, false, false, false])
    }

    @Test func ambienceFadesInTwoSecondsAndDrivesTheLamp() async {
        let scene = await scene()
        scene.reduceMotion = true
        scene.advance(by: 0.1)
        #expect(scene.activity == .still)
        scene.ambience = .night
        #expect(scene.isLampOn)
        for _ in 0..<19 { scene.advance(by: 0.1) }
        #expect(scene.activity == .full)
        for _ in 0..<2 { scene.advance(by: 0.1) }
        #expect(scene.activity == .still)
        scene.toggleLamp()
        #expect(!scene.isLampOn && scene.activity == .full)
        scene.ambience = .day
        #expect(!scene.isLampOn)
    }

    @Test func nothingMovesWhilePaused() async {
        let scene = await scene()
        scene.reduceMotion = false
        scene.apply(state: PlaybackState(track: track("a"), isPlaying: true, timestamp: Date()), history: [])
        scene.advance(by: 3)
        #expect(scene.activity == .full)
        scene.isPaused = true
        #expect(scene.activity == .still)
        func pose(_ entity: Entity) -> [float4x4] {
            [entity.transform.matrix] + entity.children.flatMap(pose)
        }
        let before = pose(scene.root)
        scene.advance(by: 1)
        #expect(pose(scene.root) == before)
        scene.isPaused = false
        scene.advance(by: 0.05)
        #expect(pose(scene.root) != before)
    }

    @Test func drawsLessOftenWhenLittleMoves() async {
        let scene = await scene()
        scene.reduceMotion = false
        #expect(scene.activity == .swaying && scene.frameRate == 10)
        scene.apply(state: PlaybackState(track: track("a"), isPlaying: true, timestamp: Date()), history: [])
        #expect(scene.frameRate == 30)
        for _ in 0..<10 { scene.advance(by: 1) }
        #expect(scene.activity == .playing && scene.frameRate == 15)
        scene.ambience = .night
        #expect(scene.frameRate == 30)
        scene.apply(state: PlaybackState(track: track("a"), timestamp: Date()), history: [])
        for _ in 0..<10 { scene.advance(by: 1) }
        #expect(scene.activity == .still)
    }

    /// The scene joins parts of the turntable and of the sleeves; this must not lose or move any of them.
    @Test func joinedPartsKeepTheirShape() async throws {
        func parts(_ entity: Entity) -> Int {
            let own = entity.components[ModelComponent.self]?.mesh.contents.models.map(\.parts.count).reduce(0, +) ?? 0
            return entity.children.map(parts).reduce(own, +)
        }
        let scene = await scene()
        let plain = TurntableEntity()
        let sleeve = SleeveEntity(size: 0.315), joinedSleeve = SleeveEntity(size: 0.315)
        RoomMerge.merge(joinedSleeve)
        for (original, joined) in [(plain as Entity, scene.turntable as Entity), (sleeve, joinedSleeve)] {
            let a = ModelGeometry(original), b = ModelGeometry(joined)
            #expect(a.indices.count == b.indices.count)
            #expect(length(a.low - b.low) < 1e-4 && length(a.high - b.high) < 1e-4)
            #expect(parts(joined) < parts(original) * 2 / 3)
        }
        for name in ["label", "lamp"] {
            let entity = try #require(scene.turntable.findEntity(named: name))
            #expect(entity.components.has(ModelComponent.self))
        }
        // The arm still moves as a whole.
        let arm = try #require(scene.turntable.findEntity(named: "tonearm"))
        #expect(!ModelGeometry(arm).isEmpty)
        #expect(ModelGeometry(arm).indices.count == ModelGeometry(try #require(plain.findEntity(named: "tonearm"))).indices.count)
    }

    // MARK: Pictures

    private func color(of image: CGImage, _ x: Int, _ y: Int) throws -> SIMD4<Int> {
        let context = Raster.context(width: image.width, height: image.height)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let bytes = try #require(context.data).assumingMemoryBound(to: UInt8.self) + y * context.bytesPerRow + x * 4
        return SIMD4(Int(bytes[0]), Int(bytes[1]), Int(bytes[2]), Int(bytes[3]))
    }

    /// Mean of the image, 0...255.
    private func brightness(_ image: CGImage) throws -> Int {
        let context = Raster.context(width: 1, height: 1)
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return try color(of: try #require(context.makeImage()), 0, 0).y
    }

    @Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil))
    func snapshotsFollowTheAmbienceAndTheBackground() async throws {
        let scene = await scene()
        scene.isPaused = true
        let size = CGSize(width: 480, height: 300)
        let day = try await scene.snapshot(size: size)
        #expect(day.width == 480 && day.height == 300)
        scene.ambience = .night
        let night = try await scene.snapshot(size: size)
        #expect(try brightness(day) > brightness(night) + 40)
        #expect(try color(of: day, 240, 4).w == 255)
        scene.transparentBackground = true
        let clear = try await scene.snapshot(size: size)
        #expect(try color(of: clear, 240, 4).w == 0)
        #expect(try color(of: clear, 240, 200).w == 255)
        await #expect(throws: RoomSnapshotError.self) { try await scene.snapshot(size: .zero) }
    }

    @Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil))
    func photoFillsTheFrame() async throws {
        let photo = try writePhoto()
        defer { try? FileManager.default.removeItem(at: photo) }
        var layout = RoomScene.defaultLayout()
        let index = try #require(layout.objects.firstIndex { $0.assetID == "hanging_picture_frame_01" })
        layout.objects[index].photoPath = photo.path
        let scene = await scene(layout)
        let size = CGSize(width: 480, height: 300)
        let image = try await scene.snapshot(size: size)
        let rect = try #require(scene.rect(of: try id("hanging_picture_frame_01"), viewSize: size))
        for (x, y) in [(0.3, 0.3), (0.5, 0.5), (0.7, 0.7)] {
            let pixel = try color(of: image, Int(rect.minX + rect.width * x), Int(rect.minY + rect.height * y))
            // The warm light adds some red.
            #expect(pixel.y > pixel.x + 60 && pixel.y > pixel.z + 60, "\(pixel)")
        }
    }

    /// Writes the reference pictures of `ROOM_DECOR` to `ROOM_RENDER_DIR`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["ROOM_RENDER_DIR"] != nil))
    func referencePictures() async throws {
        let directory = URL(fileURLWithPath: ProcessInfo.processInfo.environment["ROOM_RENDER_DIR"]!)
        let decor = ProcessInfo.processInfo.environment["ROOM_DECOR"].flatMap(Decor.init(rawValue:)) ?? .salon
        let scene = await scene(RoomScene.defaultLayout(decor))
        let tint = ProcessInfo.processInfo.environment["ROOM_TINT"].flatMap(Int.init)
        let tracks = (0..<6).map { track("\($0)", artwork: cover($0 + (tint ?? 0))) }
        scene.apply(
            state: PlaybackState(track: tracks[0], isPlaying: true, elapsed: 60, timestamp: Date()),
            history: Array(tracks.dropFirst()), upcoming: decor == .desk ? Array(tracks.dropFirst()) : [])
        scene.lampFollowsCover = tint != nil
        await scene.waitUntilLoaded()
        scene.advance(by: 6)
        for ambience in Ambience.allCases {
            for framing in CameraFraming.allCases {
                (scene.ambience, scene.framing) = (ambience, framing)
                let image = try await scene.snapshot(size: CGSize(width: 1920, height: 1200))
                let url = directory.appendingPathComponent("\(ambience.rawValue)-\(framing.rawValue).png")
                let file = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
                CGImageDestinationAddImage(file, image, nil)
                #expect(CGImageDestinationFinalize(file))
            }
        }
    }

    private func cover(_ index: Int) -> Data? {
        let palette: [((CGFloat, CGFloat, CGFloat), (CGFloat, CGFloat, CGFloat))] = [
            ((0.12, 0.33, 0.36), (0.93, 0.76, 0.5)), ((0.8, 0.34, 0.24), (0.95, 0.85, 0.7)),
            ((0.88, 0.7, 0.35), (0.2, 0.2, 0.25)), ((0.2, 0.24, 0.42), (0.85, 0.55, 0.5)),
            ((0.9, 0.87, 0.8), (0.35, 0.4, 0.25)), ((0.3, 0.16, 0.2), (0.9, 0.6, 0.3)),
        ]
        let (back, front) = palette[index % palette.count]
        let context = Raster.context(width: 600, height: 600)
        context.setFillColor(CGColor(srgbRed: back.0, green: back.1, blue: back.2, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 600, height: 600))
        context.setFillColor(CGColor(srgbRed: front.0, green: front.1, blue: front.2, alpha: 1))
        switch index % 4 {
        case 0: context.fillEllipse(in: CGRect(x: 150, y: 180, width: 300, height: 300))
        case 1: for i in 0..<5 { context.fill(CGRect(x: 0, y: 60 + i * 102, width: 600, height: 48)) }
        case 2: context.addLines(between: [.zero, CGPoint(x: 600, y: 0), CGPoint(x: 600, y: 600)]); context.fillPath()
        default: context.fill(CGRect(x: 72, y: 72, width: 456, height: 300))
        }
        let data = NSMutableData()
        guard let image = context.makeImage(),
            let file = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(file, image, nil)
        return CGImageDestinationFinalize(file) ? data as Data : nil
    }
}
