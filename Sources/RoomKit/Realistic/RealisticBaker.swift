import AppKit
import CryptoKit
import FaceBCore
import Foundation

/// Computes the images of a room arranged by the user, with Blender when it is installed.
@MainActor
public final class RealisticBaker {
    /// Called when `progress` or `failure` changes, and when images become ready.
    public var onChange: (() -> Void)?
    /// From 0 to 1 while Blender works.
    public private(set) var progress: Double?
    public private(set) var failure: String?

    /// For tests: small images are enough.
    var adjust: ((inout Job) -> Void)?

    private let directory: URL
    private var process: Process?
    private var watch: Task<Void, Never>?
    private var isCancelled = false
    private var last: (layout: RoomLayout, pack: RealisticPack?)?

    public init(directory: URL = defaultStorageDirectory.appendingPathComponent("Realistic", isDirectory: true)) {
        self.directory = directory
    }

    public static var blender: URL? {
        let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "org.blenderfoundation.blender")
            ?? URL(fileURLWithPath: "/Applications/Blender.app")
        let program = app.appendingPathComponent("Contents/MacOS/Blender")
        return FileManager.default.isExecutableFile(atPath: program.path) ? program : nil
    }

    /// The images of this layout, bundled or computed on this Mac. Cheap to call again with the same layout.
    public func pack(for layout: RoomLayout) -> RealisticPack? {
        if let last, last.layout == layout { return last.pack }
        let pack = RealisticPack.matches(layout)
            ? RealisticPack.bundled : RealisticPack(directory: folder(for: layout))
        last = (layout, pack)
        return pack
    }

    public func start(_ layout: RoomLayout, catalog: [AssetDescriptor]) {
        guard process == nil else { return }
        failure = nil
        guard let blender = Self.blender else { return fail("Blender n’est pas installé.") }
        let files = FileManager.default
        let target = folder(for: layout), partial = target.appendingPathExtension("partial")
        do {
            // A stopped run of the same layout goes on from where it was, and a new framing keeps the images of the others.
            if !files.fileExists(atPath: partial.path), files.fileExists(atPath: target.path) {
                try files.copyItem(at: target, to: partial)
            }
            try files.createDirectory(at: partial, withIntermediateDirectories: true)
            let job = partial.appendingPathComponent("room.json"), log = partial.appendingPathComponent("blender.log")
            var room = Self.job(layout, catalog: catalog, output: partial)
            adjust?(&room)
            try JSONEncoder().encode(room).write(to: job)
            // The log of a run that failed stays readable after a new try.
            let previous = partial.appendingPathComponent("blender-previous.log")
            if files.fileExists(atPath: log.path) {
                try? files.removeItem(at: previous)
                try? files.moveItem(at: log, to: previous)
            }
            files.createFile(atPath: log.path, contents: nil)
            let output = try FileHandle(forWritingTo: log)
            let process = Process()
            process.executableURL = blender
            process.arguments = [
                "-b", "--factory-startup", "--disable-autoexec", "--python-exit-code", "1", "-P",
                RoomKitResources.directory.appendingPathComponent("bake/bake.py").path, "--", job.path,
            ]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = output
            process.standardError = output
            process.qualityOfService = .utility
            process.terminationHandler = { [weak self] process in
                let succeeded = process.terminationReason == .exit && process.terminationStatus == 0
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self?.ended(succeeded, from: partial, to: target) }
                }
            }
            isCancelled = false
            try process.run()
            self.process = process
            progress = 0
            follow(partial, images: room.cameras.count * RealisticPack.Light.allCases.count * Self.armPositions)
            onChange?()
        } catch {
            fail(error.localizedDescription)
        }
    }

    public func cancel() {
        guard let process else { return }
        isCancelled = true
        process.terminate()
    }

    // MARK: Job

    /// Rest, lowered and raised positions: the defaults of `bake.py`.
    private static let armPositions = 1 + 24 + 16

    struct Job: Encodable {
        struct Object: Encodable {
            var assetID: String
            var position: SIMD3<Float>
            var rotationY: Float
            var scale: Float
            var path: String?
            var frame: String?
        }

        struct Camera: Encodable {
            var camera: RoomCamera

            func encode(to encoder: any Encoder) throws {
                var values = encoder.unkeyedContainer()
                try values.encode(camera.position)
                try values.encode(camera.orientation.vector)
                try values.encode(camera.fieldOfView)
            }
        }

        var resources: String
        var output: String
        var width = 2560
        var samples = 128
        var armSamples = 48
        var objects: [Object]
        var cameras: [String: Camera]
    }

    static func job(_ layout: RoomLayout, catalog: [AssetDescriptor], output: URL) -> Job {
        let layout = RoomScene.resolved(layout)
        let objects = layout.objects.enumerated().compactMap { index, object -> Job.Object? in
            let descriptor = catalog.first { $0.id == object.assetID }
            guard descriptor != nil || RoomAssets.reservedIDs.contains(object.assetID) else { return nil }
            return Job.Object(
                assetID: object.assetID, position: object.position, rotationY: object.rotationY,
                scale: RoomAssets.effectiveScale(of: object, descriptor),
                path: descriptor.map { RoomAssets.url(for: $0).path },
                frame: descriptor?.isFrame == true ? RealisticPack.pictureName(index) : nil)
        }
        let cameras = layout.customCamera.map { [RealisticPack.customView: Job.Camera(camera: RoomCamera($0))] }
            ?? Dictionary(uniqueKeysWithValues: CameraFraming.allCases.map {
                ($0.rawValue, Job.Camera(camera: Framing.of($0, aspect: 1.6).camera(aspect: 1.6)))
            })
        return Job(
            resources: RoomKitResources.directory.path, output: output.path,
            objects: objects, cameras: cameras)
    }

    /// Named after what is computed, so that the same arrangement always finds its images.
    private func folder(for layout: RoomLayout) -> URL {
        var text = "2"
        for o in RoomScene.resolved(layout).objects {
            text += "|\(o.assetID) \(o.position) \(o.rotationY) \(o.scale)"
        }
        text += "|"
        if let camera = layout.customCamera { text += "\(camera.position) \(camera.target) \(camera.fieldOfView)" }
        let hash = SHA256.hash(data: Data(text.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(hash, isDirectory: true)
    }

    // MARK: Progress

    private func follow(_ folder: URL, images: Int) {
        watch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let self, !Task.isCancelled else { return }
                let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
                let done = min(Double(names.count { $0.hasSuffix(".label.exr") }) / Double(images), 1)
                guard done != progress else { continue }
                progress = done
                onChange?()
            }
        }
    }

    private func ended(_ succeeded: Bool, from partial: URL, to target: URL) {
        watch?.cancel()
        process = nil
        progress = nil
        last = nil
        guard !isCancelled else { onChange?(); return }
        guard succeeded, RealisticPack(directory: partial) != nil else {
            return fail("Le calcul a échoué. Détails : \(partial.appendingPathComponent("blender.log").path)")
        }
        let files = FileManager.default
        do {
            if files.fileExists(atPath: target.path) { try files.removeItem(at: target) }
            try files.moveItem(at: partial, to: target)
            // About 150 MB each: only the latest arrangement is kept.
            for old in try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            where old.lastPathComponent != target.lastPathComponent { try? files.removeItem(at: old) }
            onChange?()
        } catch {
            fail(error.localizedDescription)
        }
    }

    private func fail(_ message: String) {
        failure = message
        RoomAssets.log.error("Realistic images: \(message, privacy: .public)")
        onChange?()
    }
}
