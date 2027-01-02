import FaceBCore
import Foundation
import RoomKit

/// Everything that can stand in a room: the bundled objects and the imported ones.
///
/// Give this list to every `RoomScene`, so that imported objects show on each screen.
public enum EditorCatalog {
    public static func descriptors(directory: URL = defaultStorageDirectory) -> [AssetDescriptor] {
        RoomAssets.bundledCatalog() + ImportLibrary(directory: directory).descriptors()
    }

    static let importCategory = "import"

    static let categories = ["meuble", "tableau", "lampe", "plante", "sculpture", "objet", importCategory]

    static func title(ofCategory category: String) -> String {
        switch category {
        case "meuble": "Meubles"
        case "tableau": "Tableaux"
        case "lampe": "Lampes"
        case "plante": "Plantes"
        case "sculpture": "Sculptures"
        case "objet": "Objets"
        case importCategory: "Mes modèles"
        default: category.capitalized
        }
    }

    static let builtInNames = [
        RoomAssets.turntableID: "Platine vinyle",
        RoomAssets.currentSleeveID: "Pochette en cours",
        RoomAssets.previousSleeveID: "Pochette précédente",
        RoomAssets.nextSleeveID: "Pochette suivante",
        RoomAssets.recentStackID: "Pochettes récentes",
        RoomAssets.pileID: "Pile de pochettes",
    ]

    static func title(of support: Support) -> String {
        switch support {
        case .floor: "Sol"
        case .furniture: "Meuble"
        case .wall: "Mur"
        }
    }
}
