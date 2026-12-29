import Foundation

public final class SettingsStore: Sendable {
    private let file: JSONFile<AppSettings>

    public init(directory: URL = defaultStorageDirectory) {
        file = JSONFile(url: directory.appendingPathComponent("settings.json"))
    }

    public func load() -> AppSettings { file.load() ?? AppSettings() }

    public func save(_ settings: AppSettings) throws { try file.save(settings) }
}

public final class LayoutStore: Sendable {
    private let file: JSONFile<RoomLayout>

    public init(directory: URL = defaultStorageDirectory) {
        file = JSONFile(url: directory.appendingPathComponent("layout.json"))
    }

    public func load() -> RoomLayout { file.load() ?? RoomLayout() }

    public func save(_ layout: RoomLayout) throws { try file.save(layout) }
}

/// `~/Library/Application Support/FaceB`
public var defaultStorageDirectory: URL {
    URL.applicationSupportDirectory.appendingPathComponent("FaceB", isDirectory: true)
}

private struct JSONFile<Value: Codable>: Sendable {
    let url: URL

    /// Returns `nil` when the file is missing or unreadable. An unreadable file is renamed to `.bak`.
    func load() -> Value? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            return try JSONDecoder().decode(Value.self, from: Data(contentsOf: url))
        } catch {
            let backup = url.appendingPathExtension("bak")
            try? FileManager.default.removeItem(at: backup)
            try? FileManager.default.moveItem(at: url, to: backup)
            return nil
        }
    }

    func save(_ value: Value) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(value).write(to: url, options: .atomic)
    }
}
