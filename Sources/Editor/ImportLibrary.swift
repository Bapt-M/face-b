import FaceBCore
import Foundation
import RoomKit

public enum ImportError: LocalizedError, Equatable {
    case notUSDZ
    case notRegularFile
    case tooLarge
    case unreadable
    case copyFailed

    public var errorDescription: String? {
        switch self {
        case .notUSDZ: "Ce fichier n'est pas un modèle .usdz."
        case .notRegularFile:
            "Ce n'est pas un fichier ordinaire. Les alias, les liens et les dossiers ne sont pas acceptés."
        case .tooLarge: "Ce fichier dépasse la limite de 100 Mo."
        case .unreadable: "Ce modèle ne peut pas être chargé : le fichier est endommagé ou ne contient aucun objet 3D."
        case .copyFailed: "La copie du fichier dans la bibliothèque de Face B a échoué."
        }
    }
}

/// Models added by the user: copies in `imports/`, listed in `imports.json` next to the layout.
struct ImportLibrary {
    static let sizeLimit = 100_000_000

    private struct Entry: Codable {
        var id: String
        var name: String
        /// A name inside `imports/`, never a path.
        var file: String
        var support: Support
        var defaultScale: Float
    }

    let directory: URL

    var folder: URL { directory.appendingPathComponent("imports", isDirectory: true) }
    private var index: URL { directory.appendingPathComponent("imports.json") }

    func descriptors() -> [AssetDescriptor] {
        entries().map(descriptor)
    }

    private func descriptor(_ entry: Entry) -> AssetDescriptor {
        AssetDescriptor(
            id: entry.id, name: entry.name, file: folder.appendingPathComponent(entry.file).path,
            category: EditorCatalog.importCategory, support: entry.support, defaultScale: entry.defaultScale)
    }

    private func entries() -> [Entry] {
        guard let data = try? Data(contentsOf: index) else { return [] }
        guard let entries = try? JSONDecoder().decode([Entry].self, from: data) else {
            let backup = index.appendingPathExtension("bak")
            try? FileManager.default.removeItem(at: backup)
            try? FileManager.default.moveItem(at: index, to: backup)
            return []
        }
        return entries.filter { !$0.file.contains("/") && !$0.file.hasPrefix(".") }
    }

    /// The file is untrusted: it is copied first, and the copy is what gets checked and loaded.
    @MainActor
    func add(_ source: URL, name: String, support: Support) async throws -> AssetDescriptor {
        guard source.pathExtension.lowercased() == "usdz" else { throw ImportError.notUSDZ }
        try check(source)
        let id = UUID().uuidString
        let copy = folder.appendingPathComponent("\(id).usdz")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // Fails rather than overwrite.
            try FileManager.default.copyItem(at: source, to: copy)
        } catch {
            throw ImportError.copyFailed
        }
        do {
            try check(copy)
            let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
            var entry = Entry(
                id: "import.\(id)", name: title.isEmpty ? source.deletingPathExtension().lastPathComponent : title,
                file: copy.lastPathComponent, support: support, defaultScale: 1)
            let bounds: ObjectBounds
            do {
                bounds = try await RoomScene.bounds(of: descriptor(entry))
            } catch {
                throw ImportError.unreadable
            }
            entry.defaultScale = Self.fittingScale((bounds.high - bounds.low).max(), support: support)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            do {
                try encoder.encode(entries() + [entry]).write(to: index, options: .atomic)
            } catch {
                throw ImportError.copyFailed
            }
            return descriptor(entry)
        } catch {
            try? FileManager.default.removeItem(at: copy)
            throw error
        }
    }

    private func check(_ url: URL) throws {
        // Does not follow symbolic links.
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
            attributes[.type] as? FileAttributeType == .typeRegular
        else { throw ImportError.notRegularFile }
        guard (attributes[.size] as? Int ?? .max) <= Self.sizeLimit else { throw ImportError.tooLarge }
    }

    /// Models come in any unit. A plausible size is kept, anything else is brought to a usual one.
    static func fittingScale(_ longestSide: Float, support: Support) -> Float {
        let usual: Float = switch support {
        case .floor: 0.8
        case .furniture: 0.3
        case .wall: 0.6
        }
        let plausible: ClosedRange<Float> = support == .furniture ? 0.04...0.8 : 0.1...2.2
        return plausible.contains(longestSide) ? 1 : usual / longestSide
    }
}
