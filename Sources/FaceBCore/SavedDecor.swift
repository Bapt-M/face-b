import Foundation

/// An arrangement that the user keeps under a name, with its view.
public struct SavedDecor: Sendable, Codable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    public var layout: RoomLayout
    public var view: DecorView

    public init(id: UUID = UUID(), name: String, layout: RoomLayout, view: DecorView) {
        self.id = id
        self.name = name
        self.layout = layout
        self.view = view
    }
}

public final class SavedDecorStore: Sendable {
    private let file: JSONFile<[SavedDecor]>

    public init(directory: URL = defaultStorageDirectory) {
        file = JSONFile(url: directory.appendingPathComponent("saved-decors.json"))
    }

    public func load() -> [SavedDecor] { file.load() ?? [] }

    public func save(_ decors: [SavedDecor]) throws { try file.save(decors) }
}

extension [SavedDecor] {
    /// A name stands for one decor only, whatever its case.
    public func named(_ name: String) -> SavedDecor? {
        first { $0.name.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
    }

    /// Adds the decor, or puts it in the place of the one with the same name.
    public mutating func keep(_ decor: SavedDecor) {
        guard let old = named(decor.name), let i = firstIndex(of: old) else { return append(decor) }
        self[i] = decor
        self[i].id = old.id
    }
}
