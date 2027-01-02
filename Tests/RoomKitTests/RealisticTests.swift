import CoreGraphics
import FaceBCore
import Foundation
import ImageIO
import Testing
@testable import RoomKit

@MainActor
struct RealisticTests {
    private func track(_ name: String, _ artwork: Data? = nil) -> Track {
        Track(id: name, title: name, artist: "", album: "", duration: 200, artwork: artwork, sourceBundleID: "x")
    }

    @Test func onlyTheDefaultRoomHasImages() {
        #expect(RealisticPack.matches(RoomLayout()))
        var layout = RoomScene.defaultLayout()
        #expect(RealisticPack.matches(layout))
        layout.objects[0].position.x += 0.1
        #expect(!RealisticPack.matches(layout))
        layout = RoomScene.defaultLayout()
        for i in layout.objects.indices { layout.objects[i].photoPath = "/tmp/photo.jpg" }
        #expect(RealisticPack.matches(layout))
    }

    @Test func everyArrangementHasItsOwnImages() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let baker = RealisticBaker(directory: folder)
        var layout = RoomScene.defaultLayout()
        layout.objects[0].position.x += 0.1
        #expect(baker.pack(for: layout, .wide) == nil)
        #expect(baker.pack(for: RoomLayout(), .wide)?.directory == RealisticPack.bundled?.directory)
    }

    @Test func imagesOfSavedRoomsStay() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let baker = RealisticBaker(directory: folder)
        let salons = (1...3).map { i in
            var layout = RoomScene.defaultLayout()
            layout.objects[0].position.x += Float(i) / 10
            return layout
        }
        var desk = RoomScene.defaultLayout(.desk)
        desk.objects[0].position.x += 0.1
        let folders = (salons + [desk]).map(baker.folder(for:))
        for url in folders { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        baker.kept = [salons[0]]
        try baker.removeOldImages(besides: folders[2])
        #expect(folders.map { FileManager.default.fileExists(atPath: $0.path) } == [true, false, true, true])
    }

    /// The images left out of the app are the only ones to compute for a default room.
    @Test(.enabled(if: RealisticPack.bundled(for: .desk) != nil))
    func defaultRoomsComputeOnlyTheMissingViews() throws {
        let baker = RealisticBaker(directory: URL(fileURLWithPath: "/nonexistent"))
        let output = URL(fileURLWithPath: "/tmp/out"), catalog = RoomAssets.bundledCatalog()
        let salon = RoomScene.defaultLayout(), desk = RoomScene.defaultLayout(.desk)
        #expect(Array(RealisticBaker.job(salon, catalog: catalog, output: output).cameras.keys) == ["near"])
        let job = RealisticBaker.job(desk, catalog: catalog, output: output)
        #expect(Set(job.cameras.keys) == ["wide", "mid", "close", "television"])
        #expect(job.decor == .desk && job.objects.count == desk.objects.count)
        #expect(baker.pack(for: desk, .near)?.directory == RealisticPack.bundled(for: .desk)?.directory)
        #expect(baker.pack(for: desk, .wide) == nil)

        let room = try #require(RealisticPack.bundled(for: .desk).flatMap { RealisticRoom(pack: $0) })
        room.framing = .near
        for size in [CGSize(width: 1512, height: 982), CGSize(width: 1920, height: 1080)] {
            for spot in [Hotspot.next, .turntable, .current, .stack] {
                #expect(room.hotspotRect(spot, viewSize: size) != nil, "\(spot)")
            }
            #expect(room.hotspotRect(.previous, viewSize: size) == nil)
        }
    }

    @Test func jobDescribesTheRoom() throws {
        var layout = RoomScene.defaultLayout()
        layout.objects.insert(PlacedObject(assetID: "gone", position: .zero, support: .floor), at: 0)
        let frame = try #require(layout.objects.firstIndex { $0.assetID == "hanging_picture_frame_01" })
        let catalog = RoomAssets.bundledCatalog(), output = URL(fileURLWithPath: "/tmp/out")
        let job = RealisticBaker.job(layout, catalog: catalog, output: output)
        #expect(job.objects.count == layout.objects.count - 1)
        #expect(job.objects.first { $0.assetID == RoomAssets.turntableID }?.path == nil)
        for object in job.objects { if let path = object.path { #expect(FileManager.default.fileExists(atPath: path)) } }
        #expect(job.objects.compactMap(\.frame) == [RealisticPack.pictureName(frame)])
        #expect(Set(job.cameras.keys) == ["wide", "mid", "close", "near", "television"])

        let json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(job)) as? [String: Any])
        let camera = try #require((json["cameras"] as? [String: [Any]])?["wide"])
        #expect((camera[0] as? [Double])?.count == 3 && (camera[1] as? [Double])?.count == 4 && camera[2] is Double)

        layout.customCamera = CameraPose(position: [0, 1.5, 4], target: [0, 1, 0], fieldOfView: 30)
        #expect(Array(RealisticBaker.job(layout, catalog: catalog, output: output).cameras.keys) == ["custom"])
    }

    /// Runs Blender on a rearranged room for about a minute. `REALISTIC_BAKE` is the folder of the picture.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["REALISTIC_BAKE"] != nil))
    func rearrangedRoomIsComputed() async throws {
        let out = URL(fileURLWithPath: ProcessInfo.processInfo.environment["REALISTIC_BAKE"]!)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        var layout = RoomScene.defaultLayout()
        let bust = try #require(layout.objects.firstIndex { $0.assetID == "marble_bust_01" })
        layout.objects[bust].assetID = "horse_statue_01"
        layout.objects[bust].scale = 1.2
        layout.customCamera = CameraPose(position: [0.6, 1.4, 4], target: [0.1, 0.9, 0], fieldOfView: 30)
        let baker = RealisticBaker(directory: folder)
        baker.adjust = { ($0.width, $0.samples, $0.armSamples) = (800, 16, 4) }
        var steps: [Double] = []
        baker.onChange = { [unowned baker] in if let progress = baker.progress { steps.append(progress) } }
        baker.start(layout, catalog: RoomAssets.bundledCatalog())
        while baker.progress != nil { try await Task.sleep(for: .milliseconds(200)) }
        #expect(baker.failure == nil)
        #expect(steps.count > 2 && steps == steps.sorted())
        let pack = try #require(baker.pack(for: layout, .wide))
        #expect(pack.directory.deletingLastPathComponent().path == folder.path)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 1)

        let room = try #require(RealisticRoom(pack: pack))
        room.apply(state: PlaybackState(track: track("a"), isPlaying: true, elapsed: 60), history: [], upcoming: [])
        room.advance(by: 8)
        let image = try #require(await room.snapshot(size: CGSize(width: 1200, height: 750)))
        let url = out.appendingPathComponent("rearranged.png")
        let file = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(file, image, nil)
        #expect(CGImageDestinationFinalize(file))
    }

    @Test func screensThatFit() {
        #expect(RealisticPack.fits(CGSize(width: 1512, height: 982)))
        #expect(RealisticPack.fits(CGSize(width: 2560, height: 1440)))
        #expect(!RealisticPack.fits(CGSize(width: 3440, height: 1440)))
        #expect(!RealisticPack.fits(CGSize(width: 1080, height: 1920)))
        #expect(!RealisticPack.fits(.zero))
    }

    @Test func missingImagesAreRefused() {
        #expect(RealisticPack(directory: URL(fileURLWithPath: "/nowhere")) == nil)
    }

    /// Images computed before a framing existed stay usable for the others.
    @Test(.enabled(if: RealisticPack.bundled != nil))
    func aMissingFramingKeepsTheOthers() async throws {
        let bundled = try #require(RealisticPack.bundled)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for file in try FileManager.default.contentsOfDirectory(at: bundled.directory, includingPropertiesForKeys: nil)
        where file.lastPathComponent != "scene.json" && !file.lastPathComponent.hasPrefix("television") {
            try FileManager.default.createSymbolicLink(
                at: folder.appendingPathComponent(file.lastPathComponent), withDestinationURL: file)
        }
        let data = try Data(contentsOf: bundled.directory.appendingPathComponent("scene.json"))
        var info = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        var views = try #require(info["views"] as? [String: Any])
        views["television"] = nil
        func write() throws {
            info["views"] = views
            try JSONSerialization.data(withJSONObject: info).write(to: folder.appendingPathComponent("scene.json"))
        }
        try write()
        let pack = try #require(RealisticPack(directory: folder))
        #expect(CameraFraming.allCases.filter(pack.shows) == [.wide, .mid, .close])
        #expect(pack.hasSameImages(as: RealisticPack(directory: folder)))
        #expect(!pack.hasSameImages(as: bundled) && !pack.hasSameImages(as: nil))
        let room = try #require(RealisticRoom(pack: pack))
        room.framing = .television
        await room.waitUntilLoaded()
        #expect(room.hotspotRect(.turntable, viewSize: CGSize(width: 1512, height: 982)) == nil)
        views["wide"] = nil
        try write()
        #expect(RealisticPack(directory: folder).flatMap { RealisticRoom(pack: $0) } != nil)
        #expect(!pack.hasSameImages(as: RealisticPack(directory: folder)))
        views = [:]
        try write()
        #expect(RealisticPack(directory: folder) == nil)
    }

    /// The front edge of the furniture stays at the bottom of the screen: only the top is cut.
    @Test(.enabled(if: RealisticPack.bundled != nil))
    func televisionViewIsCutAtTheTopOnly() throws {
        let pack = try #require(RealisticPack.bundled), size = CGSize(width: 1920, height: 1080)
        let television = pack.placement(in: size, .television), wide = pack.placement(in: size, .wide)
        #expect(abs(television.origin.y + pack.size.height * television.scale - size.height) < 0.01)
        #expect(abs(wide.origin.y * 2 + pack.size.height * wide.scale - size.height) < 0.01)
    }

    @Test(.enabled(if: RealisticPack.bundled != nil))
    func bundledImagesAreComplete() throws {
        let pack = try #require(RealisticPack.bundled)
        #expect(Set(pack.views.keys) == Set(CameraFraming.allCases).subtracting([.near]))
        for (framing, view) in pack.views {
            #expect(Set(view.quads.map(\.name)).isSuperset(of: ["previous", "current", "next", "stack0"]))
            for light in RealisticPack.Light.allCases {
                let arms = ["rest"] + (0..<pack.lowered).map { RealisticFrame.Arm.lowered($0).name }
                    + (0..<pack.raised).map { RealisticFrame.Arm.raised($0).name }
                let names = [".base", ".gain"] + arms.flatMap { ["-\($0).delta", "-\($0).label"] }
                let missing = names.filter {
                    !FileManager.default.fileExists(atPath: pack.url(framing, light, $0).path)
                }
                #expect(missing.isEmpty, "\(framing) \(light)")
            }
        }
    }

    @Test(.enabled(if: RealisticPack.bundled != nil))
    func hotspotsStayInsideTheScreen() throws {
        let room = try #require(RealisticPack.bundled.flatMap({ RealisticRoom(pack: $0) }))
        for framing in CameraFraming.allCases where framing != .near {
            room.framing = framing
            for size in [CGSize(width: 1512, height: 982), CGSize(width: 1920, height: 1080), CGSize(width: 1024, height: 768)] {
                for spot in [Hotspot.previous, .next, .turntable, .current, .stack] {
                    // A 4:3 screen cuts the picture before the other sleeves in the close view.
                    if spot == .stack, framing == .close, size.width / size.height < 1.4 {
                        #expect(room.hotspotRect(spot, viewSize: size) == nil)
                        continue
                    }
                    let rect = try #require(room.hotspotRect(spot, viewSize: size))
                    #expect(CGRect(origin: .zero, size: size).contains(rect))
                }
            }
        }
    }

    @Test(.enabled(if: RealisticPack.bundled != nil))
    func framesShowTheirOwnImage() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func picture(_ name: String, _ color: CGColor) throws -> String {
            let context = Raster.context(width: 300, height: 400)
            context.setFillColor(color)
            context.fill(CGRect(x: 0, y: 0, width: 300, height: 400))
            let url = folder.appendingPathComponent(name)
            let file = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
            CGImageDestinationAddImage(file, try #require(context.makeImage()), nil)
            #expect(CGImageDestinationFinalize(file))
            return url.path
        }
        let pack = try #require(RealisticPack.bundled)
        var layout = RoomScene.defaultLayout()
        let index = try #require(layout.objects.firstIndex { $0.assetID == "hanging_picture_frame_01" })
        let quad = try #require(pack.views[.wide]?.quads.first { $0.name == RealisticPack.pictureName(index) })
        let middle = quad.corners.reduce(CGPoint.zero) { CGPoint(x: $0.x + $1[0] / 4, y: $0.y + $1[1] / 4) }
        let room = try #require(RealisticRoom(pack: pack, layout: layout))
        room.framing = .wide

        func color() async throws -> [UInt8] {
            let image = try #require(await room.snapshot(size: pack.size))
            var pixel = [UInt8](repeating: 0, count: 4)
            let context = try #require(CGContext(
                data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(
                x: -middle.x, y: middle.y - CGFloat(image.height), width: CGFloat(image.width), height: CGFloat(image.height)))
            context.flush()
            return pixel
        }
        layout.objects[index].photoPath = try picture("green.png", CGColor(red: 0, green: 0.8, blue: 0, alpha: 1))
        room.layout = layout
        let green = try await color()
        #expect(Int(green[1]) > Int(green[0]) + 40 && Int(green[1]) > Int(green[2]) + 40, "\(green)")
        layout.objects[index].photoPath = try picture("blue.png", CGColor(red: 0, green: 0, blue: 0.9, alpha: 1))
        room.layout = layout
        let blue = try await color()
        #expect(Int(blue[2]) > Int(blue[0]) + 40 && Int(blue[2]) > Int(blue[1]) + 40, "\(blue)")
    }

    /// `REALISTIC_PACK`, `REALISTIC_COVERS` and `REALISTIC_OUT` are folders, `REALISTIC_PHOTO` a picture for the frames.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["REALISTIC_OUT"] != nil))
    func pictures() async throws {
        let environment = ProcessInfo.processInfo.environment
        let out = URL(fileURLWithPath: environment["REALISTIC_OUT"]!)
        let pack = try #require(environment["REALISTIC_PACK"].map { URL(fileURLWithPath: $0) }
            .flatMap(RealisticPack.init(directory:)) ?? RealisticPack.bundled)
        let covers = try environment["REALISTIC_COVERS"].map {
            try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: $0), includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "jpg" }.sorted { $0.path < $1.path }.map { try Data(contentsOf: $0) }
        } ?? []
        var tracks = covers.enumerated().map { track("\($0.offset)", $0.element) }
        // `REALISTIC_FIRST` is the number of the cover being played.
        if let first = environment["REALISTIC_FIRST"].flatMap(Int.init) { tracks.swapAt(0, first) }
        var layout = RoomScene.defaultLayout(environment["ROOM_DECOR"].flatMap(Decor.init(rawValue:)) ?? .salon)
        for i in layout.objects.indices { layout.objects[i].photoPath = environment["REALISTIC_PHOTO"] }
        let room = try #require(RealisticRoom(pack: pack, layout: layout))
        let framings = environment["REALISTIC_FRAMING"].flatMap(CameraFraming.init(rawValue:)).map { [$0] }
            ?? CameraFraming.allCases.filter(pack.shows)
        for framing in framings {
            room.framing = framing
            for ambience in Ambience.allCases {
                room.ambience = ambience
                room.apply(
                    state: PlaybackState(track: tracks.first ?? track("a"), isPlaying: true, elapsed: 60),
                    history: tracks.last.map { [$0] } ?? [], upcoming: Array(tracks.dropFirst().dropLast()))
                room.advance(by: 8)
                room.lampFollowsCover = environment["ROOM_TINT"] != nil
                await room.waitUntilLoaded()
                room.advance(by: 4)
                let image = try #require(await room.snapshot(size: CGSize(width: 1920, height: 1200)))
                let url = out.appendingPathComponent("app-\(ambience.rawValue)-\(framing.rawValue).png")
                let file = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
                CGImageDestinationAddImage(file, image, nil)
                #expect(CGImageDestinationFinalize(file))
            }
        }
    }
}
