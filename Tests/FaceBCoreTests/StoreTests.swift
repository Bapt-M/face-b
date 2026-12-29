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
}

@Test func aSettingsFileWithoutPlayersFollowsDeezerOnly() throws {
    let old = Data(#"{"ambience":"night","allowAllApps":true}"#.utf8)
    let settings = try JSONDecoder().decode(AppSettings.self, from: old)
    #expect(settings.players == [.deezer])
    #expect(AppSettings().players == [.deezer])
    #expect(!AppSettings().allowAllApps)
}
