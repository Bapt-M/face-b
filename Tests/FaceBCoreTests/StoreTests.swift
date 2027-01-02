import FaceBCore
import Foundation
import Testing

@Suite struct StoreTests {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("faceb-tests-\(UUID().uuidString)", isDirectory: true)

    func exists(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: directory.appendingPathComponent(name).path)
    }

    func write(_ text: String, to name: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: directory.appendingPathComponent(name))
    }

    @Test func missingFilesGiveDefaults() {
        defer { try? FileManager.default.removeItem(at: directory) }
        let settings = SettingsStore(directory: directory).load()
        #expect(settings == AppSettings())
        #expect(settings.clickZonesEnabled)
        #expect(!settings.allowAllApps)
        #expect(settings.enabledDisplayIDs == nil)
        #expect(LayoutStore(directory: directory).load() == RoomLayout())
    }

    @Test func settingsRoundTrip() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        var settings = AppSettings()
        settings.ambience = .night
        settings.framing = .close
        settings.transparentBackground = true
        settings.clickZonesEnabled = false
        settings.allowAllApps = true
        settings.enabledDisplayIDs = ["1", "2"]
        settings.launchAtLogin = true
        try SettingsStore(directory: directory).save(settings)
        #expect(SettingsStore(directory: directory).load() == settings)
    }

    @Test func layoutRoundTrip() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let object = PlacedObject(assetID: "lamp", position: [1, 2, 3], rotationY: 0.5, scale: 1.5, support: .furniture, photoPath: "photo.jpg")
        let layout = RoomLayout(
            objects: [object],
            customCamera: CameraPose(position: [0, 1, 2], target: [0, 0, 0], fieldOfView: 45)
        )
        try LayoutStore(directory: directory).save(layout)
        #expect(LayoutStore(directory: directory).load() == layout)

        // Another decor has its own arrangement.
        let desk = LayoutStore(directory: directory, decor: .desk)
        #expect(desk.load() == RoomLayout(decor: .desk))
        try desk.save(RoomLayout(decor: .desk, framePhotoPath: "desk.png"))
        #expect(desk.load().framePhotoPath == "desk.png")
        #expect(LayoutStore(directory: directory).load() == layout)
    }

    @Test func olderFilesShareTheirPhotoBetweenTheFrames() throws {
        let object = """
            {"id": "%@", "assetID": "x", "position": [0, 0, 0], "rotationY": 0, "scale": 1, "support": "%@"}
            """
        let objects = ["wall", "floor", "wall"].map { String(format: object, UUID().uuidString, $0) }
        let json = #"{"framePhotoPath": "photo.jpg", "objects": ["# + objects.joined(separator: ",") + "]}"
        let layout = try JSONDecoder().decode(RoomLayout.self, from: Data(json.utf8))
        #expect(layout.objects.map(\.photoPath) == ["photo.jpg", nil, "photo.jpg"])
        #expect(layout.framePhotoPath == nil)
    }

    @Test func missingKeysKeepDefaults() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        try write(#"{"allowAllApps": true}"#, to: "settings.json")
        var expected = AppSettings()
        expected.allowAllApps = true
        #expect(SettingsStore(directory: directory).load() == expected)
        #expect(!exists("settings.json.bak"))
    }

    @Test func corruptSettingsAreKeptAside() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        try write("{ not json", to: "settings.json")
        #expect(SettingsStore(directory: directory).load() == AppSettings())
        #expect(!exists("settings.json"))
        let backup = try String(contentsOf: directory.appendingPathComponent("settings.json.bak"), encoding: .utf8)
        #expect(backup == "{ not json")
    }

    @Test func corruptLayoutReplacesOlderBackup() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        try write("old", to: "layout.json.bak")
        try write("[]", to: "layout.json")
        #expect(LayoutStore(directory: directory).load() == RoomLayout())
        let backup = try String(contentsOf: directory.appendingPathComponent("layout.json.bak"), encoding: .utf8)
        #expect(backup == "[]")
    }

    @Test func savedDecorsComeBackWithTheirView() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SavedDecorStore(directory: directory)
        #expect(store.load().isEmpty)

        var settings = AppSettings(framing: .television, lyricsPlaces: [.television: LyricsPlace(x: 0.32, y: 0.25)])
        let layout = RoomLayout(objects: [
            PlacedObject(assetID: "frame", position: [0.1, 1.7, 0], rotationY: 0.3, scale: 1.1, support: .wall, photoPath: "/tmp/a.jpg"),
        ])
        var decors: [SavedDecor] = []
        decors.keep(SavedDecor(name: "Été", layout: layout, view: settings.view))
        decors.keep(SavedDecor(name: "Nuit", layout: RoomLayout(decor: .desk), view: AppSettings(decor: .desk).view))
        try store.save(decors)
        #expect(store.load() == decors)

        settings.use(.desk)
        settings.use(decors[0].layout.decor)
        settings.framing = .wide
        settings.view = decors[0].view
        #expect(settings.framing == .television)
        #expect(settings.lyricsPlaces == [.television: LyricsPlace(x: 0.32, y: 0.25)])
    }

    @Test func savingUnderTheSameNameReplaces() {
        let view = AppSettings().view
        let first = SavedDecor(name: "Mon salon", layout: RoomLayout(), view: view)
        var decors = [first]
        decors.keep(SavedDecor(name: "mon SALON", layout: RoomLayout(decor: .desk), view: view))
        #expect(decors.count == 1)
        #expect(decors[0].id == first.id && decors[0].layout.decor == .desk && decors[0].name == "mon SALON")
    }

    @Test func unreadableSavedDecorsAreSetAside() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        try write("{", to: "saved-decors.json")
        #expect(SavedDecorStore(directory: directory).load().isEmpty)
        #expect(exists("saved-decors.json.bak"))
    }
}

@Test func aSettingsFileWithoutPlayersFollowsDeezerOnly() throws {
    let old = Data(#"{"ambience":"night","allowAllApps":true}"#.utf8)
    let settings = try JSONDecoder().decode(AppSettings.self, from: old)
    #expect(settings.players == [.deezer])
    #expect(AppSettings().players == [.deezer])
    #expect(!AppSettings().allowAllApps)
}
