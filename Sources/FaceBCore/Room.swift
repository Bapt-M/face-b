import Foundation
import simd

public enum Support: String, Sendable, Codable, CaseIterable {
    case floor
    case furniture
    case wall
}

public struct AssetDescriptor: Sendable, Codable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var file: String
    public var category: String
    public var support: Support
    public var defaultScale: Float

    /// A frame shows an image that can be chosen.
    public var isFrame: Bool { category == "tableau" }

    public init(id: String, name: String, file: String, category: String, support: Support, defaultScale: Float = 1) {
        self.id = id
        self.name = name
        self.file = file
        self.category = category
        self.support = support
        self.defaultScale = defaultScale
    }
}

public struct PlacedObject: Sendable, Codable, Equatable, Identifiable {
    public var id: UUID
    public var assetID: String
    public var position: SIMD3<Float>
    public var rotationY: Float
    public var scale: Float
    public var support: Support
    /// Image shown by this object when it is a frame. `nil`: the default print.
    public var photoPath: String?

    public init(
        id: UUID = UUID(),
        assetID: String,
        position: SIMD3<Float>,
        rotationY: Float = 0,
        scale: Float = 1,
        support: Support,
        photoPath: String? = nil
    ) {
        self.id = id
        self.assetID = assetID
        self.position = position
        self.rotationY = rotationY
        self.scale = scale
        self.support = support
        self.photoPath = photoPath
    }
}

public struct CameraPose: Sendable, Codable, Equatable {
    public var position: SIMD3<Float>
    public var target: SIMD3<Float>
    public var fieldOfView: Float

    public init(position: SIMD3<Float>, target: SIMD3<Float>, fieldOfView: Float) {
        self.position = position
        self.target = target
        self.fieldOfView = fieldOfView
    }
}

public struct RoomLayout: Sendable, Codable, Equatable {
    public var decor: Decor
    public var objects: [PlacedObject]
    /// One photo for every frame, as in older files. `sharePhoto()` gives it to each of them.
    public var framePhotoPath: String?
    public var customCamera: CameraPose?

    public init(
        decor: Decor = .salon, objects: [PlacedObject] = [], framePhotoPath: String? = nil, customCamera: CameraPose? = nil
    ) {
        self.decor = decor
        self.objects = objects
        self.framePhotoPath = framePhotoPath
        self.customCamera = customCamera
    }

    // Missing keys fall back to defaults so that older files stay readable.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        decor = try values.decodeIfPresent(Decor.self, forKey: .decor) ?? decor
        objects = try values.decodeIfPresent([PlacedObject].self, forKey: .objects) ?? objects
        framePhotoPath = try values.decodeIfPresent(String.self, forKey: .framePhotoPath)
        customCamera = try values.decodeIfPresent(CameraPose.self, forKey: .customCamera)
        if !objects.isEmpty { sharePhoto() }
    }

    /// Gives the shared photo of an older file to the frames that have none. They all hang on the wall.
    public mutating func sharePhoto() {
        guard let path = framePhotoPath else { return }
        framePhotoPath = nil
        for i in objects.indices where objects[i].support == .wall && objects[i].photoPath == nil {
            objects[i].photoPath = path
        }
    }
}
