import AppKit
import FaceBCore
import Foundation
import ImageIO
import RealityKit

public enum Hotspot: Hashable, CaseIterable, Sendable {
    case previous
    case next
    case turntable
    case lamp
    /// The sleeve of the current track.
    case current
    /// The row of sleeves of the other tracks.
    case stack
}

/// The living room: loads and places the objects, follows the player, and lights the whole.
///
/// Metres, Y up. The wall is the plane z = 0, the floor y = 0, and the room extends towards +Z.
/// `position` of a `PlacedObject` is always in world space, including the height of the furniture under it.
/// Create one scene per screen: models and surface textures are shared between scenes.
@MainActor
public final class RoomScene: DesktopRoom {
    public let root = Entity()

    /// Objects that can be placed. Descriptors may be added at any time; objects already in the layout that were
    /// waiting for one then appear.
    public var catalog: [AssetDescriptor] {
        didSet {
            descriptors = Self.index(catalog)
            for object in objects.values where descriptors[object.placed.assetID] != object.descriptor {
                object.descriptor = descriptors[object.placed.assetID]
                place(object)
                load(object)
            }
            setNeedsDisplay()
        }
    }

    /// Shown literally: without objects the room is empty. See `resolved(_:)`.
    public var layout: RoomLayout {
        get { storedLayout }
        set { update(from: storedLayout, to: newValue) }
    }

    public var ambience: Ambience = .day {
        didSet {
            guard ambience != oldValue else { return }
            isLampOn = ambience == .night
            setNeedsDisplay()
        }
    }

    public private(set) var isLampOn = false

    public var lampFollowsCover = false {
        didSet { if lampFollowsCover != oldValue { tintLamps() } }
    }

    public var framing: CameraFraming = .wide {
        didSet {
            guard framing != oldValue else { return }
            if storedLayout.customCamera == nil { beginCameraMove() }
            setNeedsDisplay()
        }
    }

    /// Hides the wall and the floor; the view then shows what is behind it.
    public var transparentBackground = false {
        didSet {
            shell.isEnabled = !transparentBackground
            for object in objects.values { object.shadow.isEnabled = showsShadow(object) }
            setNeedsDisplay()
        }
    }

    /// Stops every animation and all drawing. The last image stays on screen.
    public var isPaused = false {
        didSet {
            guard isPaused != oldValue else { return }
            // The record kept playing meanwhile.
            if !isPaused { turntable.apply(state, at: Date()) }
            onActivityChange?()
        }
    }

    /// Object to outline, for an editor.
    public var highlightedObject: UUID? {
        didSet {
            guard highlightedObject != oldValue else { return }
            refreshHighlight()
            setNeedsDisplay()
        }
    }

    static let ambienceDuration = 2.0
    static let cameraDuration = 1.2

    let turntable: TurntableEntity
    let camera = PerspectiveCamera()
    private(set) var objects: [UUID: RoomObject] = [:]
    private let shell: RoomShell
    /// A room keeps the decor it was created with.
    private let decor: Decor
    private let lighting = RoomLighting()
    private var storedLayout = RoomLayout()
    private var descriptors: [String: AssetDescriptor] = [:]
    private var environmentLoad: Task<Void, Never>?
    private let highlight = ModelEntity()

    private var state = PlaybackState()
    private var history: [Track] = []
    private var upcoming: [Track] = []
    private let currentSlot = CoverSlot(), previousSlot = CoverSlot(), nextSlot = CoverSlot()
    private let turntableSlot = CoverSlot()
    private let recentSlots = (0..<6).map { _ in CoverSlot() }

    private var ambienceProgress = 0.0
    private var lampProgress = 0.0
    private var lampColor = LampColor(own: LampLight.ownColor)
    private var coverColor: SIMD3<Float>?
    private var cameraMove: (from: RoomCamera, progress: Double)?
    /// The turntable keeps moving for a while after the music stops.
    private var settling = 0.0
    var viewAspect: Float = 1.6

    /// Called when `activity` may have changed.
    var onActivityChange: (@MainActor () -> Void)?
    private(set) var needsDisplay = true
    private(set) lazy var renderer: RoomRenderer? = RoomRenderer(root: root, camera: camera)

    var reduceMotion: Bool = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
        didSet { if reduceMotion != oldValue { setNeedsDisplay() } }
    }

    public init(catalog: [AssetDescriptor], layout: RoomLayout) {
        self.catalog = catalog
        decor = layout.decor
        turntable = TurntableEntity(paleDeck: layout.decor == .desk)
        shell = RoomShell(layout.decor)
        descriptors = Self.index(catalog)
        root.name = "room"
        camera.camera.near = 0.05
        camera.camera.far = 40
        camera.camera.fieldOfViewOrientation = .vertical
        RoomMerge.merge(
            turntable,
            movable: [
                turntable.findEntity(named: "platter"), turntable.findEntity(named: "tonearm"),
                turntable.findEntity(named: "headshell")?.parent,
            ].compactMap { $0 },
            kept: ["label", "lamp"])
        for entity in [shell, lighting, camera] { root.addChild(entity) }
        lighting.illuminate(root)
        highlight.isEnabled = false
        environmentLoad = Task { [weak self, lighting] in
            await lighting.load()
            self?.setNeedsDisplay()
        }
        update(from: RoomLayout(), to: layout)
        showCovers()
    }

    private static func index(_ catalog: [AssetDescriptor]) -> [String: AssetDescriptor] {
        Dictionary(catalog.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
    }

    // MARK: Player

    /// `history` is the list of finished tracks, most recent first, without the current one.
    /// `upcoming` starts with the next one, and is empty when the player does not tell.
    public func apply(state: PlaybackState, history: [Track], upcoming: [Track] = []) {
        guard state != self.state || history != self.history || upcoming != self.upcoming else { return }
        self.upcoming = upcoming
        self.state = state
        self.history = history
        turntable.apply(state, at: Date())
        settling = 8
        showCovers()
        setNeedsDisplay()
    }

    private func showCovers() {
        func content(_ track: Track?, otherwise symbol: String) -> CoverSlot.Content {
            track?.artwork.map { .cover($0) } ?? .symbol(symbol)
        }
        func show(_ slot: CoverSlot, _ content: CoverSlot.Content, _ size: Int, _ sleeve: SleeveEntity?) {
            guard let sleeve else { return }
            slot.show(content, longestSide: size) { [weak self] content, image in
                if let image {
                    sleeve.setArtwork(image)
                } else if case .symbol(let symbol) = content {
                    sleeve.setPlaceholder(symbol: symbol)
                } else {
                    sleeve.setPlaceholder(symbol: "music.note")
                }
                self?.setNeedsDisplay()
            }
        }
        func sleeves(_ id: String) -> [SleeveEntity] {
            let content = objects.values.first { $0.placed.assetID == id }?.content
            return (content as? SleeveStand)?.sleeves ?? (content as? SleevePile)?.sleeves ?? []
        }
        let pile = sleeves(RoomAssets.pileID)
        show(currentSlot, content(state.track, otherwise: "music.note"), 1024, sleeves(RoomAssets.currentSleeveID).first)
        show(previousSlot, content(history.first, otherwise: "backward.fill"), 512,
             sleeves(RoomAssets.previousSleeveID).first)
        show(nextSlot, content(upcoming.first, otherwise: "forward.fill"), 512,
             pile.first ?? sleeves(RoomAssets.nextSleeveID).first)

        // The first one already has its own sleeve.
        let older = upcoming.isEmpty ? history.dropFirst() : upcoming.dropFirst()
        let recent = pile.isEmpty ? sleeves(RoomAssets.recentStackID) : Array(pile.dropFirst())
        let shown = !pile.isEmpty ? recent.count : older.isEmpty ? 3 : older.count
        for (i, sleeve) in recent.enumerated() {
            sleeve.isEnabled = i < shown
            guard i < shown else { continue }
            show(recentSlots[i], content(older.dropFirst(i).first, otherwise: "music.note"), 512, sleeve)
        }

        turntableSlot.show(state.track?.artwork.map { .cover($0) } ?? .blank, longestSide: 512) { [weak self] _, image in
            guard let self else { return }
            turntable.setArtwork(image)
            // A cover often comes after its track: the light waits for it.
            if image != nil || state.track == nil {
                coverColor = image.flatMap(CoverLight.color)
                tintLamps()
            }
            setNeedsDisplay()
        }
    }

    private var slots: [CoverSlot] { [currentSlot, previousSlot, nextSlot, turntableSlot] + recentSlots }

    // MARK: Layout

    private func update(from old: RoomLayout, to new: RoomLayout) {
        guard old != new || objects.isEmpty else { return }
        storedLayout = new
        if old.objects != new.objects { updateObjects(new.objects) }
        if old.customCamera != new.customCamera { cameraMove = nil }
        setNeedsDisplay()
    }

    private func updateObjects(_ list: [PlacedObject]) {
        let kept = Set(list.map(\.id))
        var changed = false
        for (id, object) in objects where !kept.contains(id) {
            object.remove()
            objects[id] = nil
            changed = true
        }
        for placed in list {
            if let object = objects[placed.id] {
                guard object.placed != placed else { continue }
                changed = true
                let sameAsset = object.placed.assetID == placed.assetID
                let samePhoto = object.placed.photoPath == placed.photoPath
                object.placed = placed
                if !sameAsset { object.descriptor = descriptors[placed.assetID] }
                place(object)
                if !sameAsset { load(object) }
                if !samePhoto { loadPhoto(of: object) }
            } else {
                let object = RoomObject(placed, descriptors[placed.assetID])
                objects[placed.id] = object
                root.addChild(object.node)
                place(object)
                load(object)
                if placed.photoPath != nil { loadPhoto(of: object) }
            }
        }
        if changed { refreshShadows() }
        refreshHighlight()
        showCovers()
    }

    private func place(_ object: RoomObject) {
        let placed = object.placed
        let values = [placed.position.x, placed.position.y, placed.position.z, placed.rotationY]
        guard values.allSatisfy(\.isFinite) else {
            RoomAssets.log.error("Object \(placed.id, privacy: .public) has an invalid position")
            return
        }
        object.node.position = placed.position
        object.node.orientation = simd_quatf(angle: placed.rotationY, axis: [0, 1, 0])
        object.node.scale = SIMD3(repeating: RoomAssets.effectiveScale(of: placed, object.descriptor))
    }

    private func load(_ object: RoomObject) {
        object.clear()
        let id = object.placed.assetID
        if RoomAssets.reservedIDs.contains(id) {
            guard !objects.values.contains(where: { $0 !== object && $0.placed.assetID == id && $0.content != nil }) else {
                RoomAssets.log.error("Only one \(id, privacy: .public) can be shown")
                return
            }
            let content: Entity = switch id {
            case RoomAssets.turntableID: turntable
            case RoomAssets.recentStackID: SleeveStand(sleeves: recentSlots.count)
            case RoomAssets.pileID: SleevePile()
            default: SleeveStand(sleeves: 1, wide: decor == .desk)
            }
            object.show(content, shape: RoomShape(ModelGeometry(content)))
            slotsOf(id).forEach { $0.reset() }
            refreshShadows()
            return
        }
        guard let descriptor = object.descriptor else {
            RoomAssets.log.error("Unknown asset \(id, privacy: .public), skipped")
            return
        }
        let url = RoomAssets.url(for: descriptor)
        object.loading = Task { [weak self, weak object] in
            do {
                let model = try await RoomModelLibrary.shared.model(at: url)
                guard !Task.isCancelled, let self, let object else { return }
                self.show(model, in: object)
            } catch {
                guard !Task.isCancelled else { return }
                RoomAssets.log.error(
                    "Cannot load \(descriptor.id, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func slotsOf(_ id: String) -> [CoverSlot] {
        switch id {
        case RoomAssets.currentSleeveID: [currentSlot]
        case RoomAssets.previousSleeveID: [previousSlot]
        case RoomAssets.nextSleeveID: [nextSlot]
        case RoomAssets.recentStackID: recentSlots
        case RoomAssets.pileID: [nextSlot] + recentSlots
        default: []
        }
    }

    private func show(_ model: RoomModel, in object: RoomObject) {
        object.model = model
        object.show(model.template.clone(recursive: true), shape: model.shape)
        if let content = object.content {
            let isArm = object.placed.assetID == "desk_lamp_arm_01"
            if let lamp = LampLight(in: content, direction: isArm ? [0.52, -0.85, 0] : nil) {
                lamp.color = lampColor.value
                lamp.level = Float(lampProgress)
                content.addChild(lamp)
                object.lamp = lamp
            }
        }
        refreshPhoto(of: object)
        refreshShadows()
        refreshHighlight()
        setNeedsDisplay()
    }

    // MARK: Shadows and highlight

    private func showsShadow(_ object: RoomObject) -> Bool {
        !(transparentBackground && object.placed.support == .floor)
    }

    private func refreshShadows() {
        let surfaces = supportSurfaces()
        for object in objects.values {
            guard let base = object.shape?.base, object.placed.support != .wall,
                object.placed.assetID != "desk_lamp_arm_01"
            else {
                object.setShadow(nil, strength: 0)
                continue
            }
            var corners: [SIMD2<Float>]?
            if object.placed.support == .furniture {
                let p = object.placed.position
                corners = surfaces.first {
                    abs($0.surface.height - p.y) < 0.02 && $0.id != object.placed.id && $0.surface.contains([p.x, p.z])
                }?.surface.corners.map { corner in
                    let q = object.node.convert(position: SIMD3(corner.x, p.y, corner.y), from: root)
                    return SIMD2(q.x, q.z)
                }
            }
            let size = base.high - base.low
            let softness = object.placed.support == .floor ? min(0.16, max(0.05, size.min() * 0.3)) : 0.022
            object.setShadow(
                .init(low: base.low, high: base.high, softness: softness, surface: corners),
                strength: object.placed.support == .floor ? 0.62 : 0.6)
            object.shadow.isEnabled = showsShadow(object)
        }
    }

    /// Flat tops of the furniture, highest first.
    func supportSurfaces() -> [(id: UUID, surface: SupportSurface)] {
        objects.values.compactMap { object -> (id: UUID, surface: SupportSurface)? in
            guard object.placed.support == .floor, let shape = object.shape, shape.hasFlatTop else { return nil }
            let (low, high) = (shape.geometry.low, shape.geometry.high)
            let corners = [(low.x, low.z), (high.x, low.z), (high.x, high.z), (low.x, high.z)].map { x, z in
                object.node.convert(position: SIMD3(x, high.y, z), to: root)
            }
            return (object.placed.id, SupportSurface(corners: corners.map { [$0.x, $0.z] }, height: corners[0].y))
        }.sorted { $0.surface.height > $1.surface.height }
    }

    private func refreshHighlight() {
        guard let object = highlightedObject.flatMap({ objects[$0] }), let shape = object.shape else {
            highlight.isEnabled = false
            highlight.removeFromParent()
            return
        }
        if highlight.parent !== object.node || !highlight.isEnabled {
            var material = UnlitMaterial(color: NSColor(srgbRed: 1, green: 0.42, blue: 0.08, alpha: 1))
            material.faceCulling = .front
            // The tonearm moves, so the outline leaves it out.
            let geometry = object.content === turntable
                ? ModelGeometry(turntable, excluding: turntable.findEntity(named: "tonearm")) : shape.geometry
            guard let mesh = geometry.shell(thickness: 0.006 / max(object.node.scale.x, 0.01)) else { return }
            highlight.model = ModelComponent(mesh: mesh, materials: [material])
            object.node.addChild(highlight)
            highlight.isEnabled = true
        }
    }

    // MARK: Photo

    private func loadPhoto(of object: RoomObject) {
        object.photoLoad?.cancel()
        object.photoLoad = nil
        guard let path = object.placed.photoPath, !path.isEmpty else {
            object.photo = nil
            refreshPhoto(of: object)
            return
        }
        object.photoLoad = Task { [weak self, weak object] in
            let image = await Self.readPhoto(path)
            guard !Task.isCancelled, let self, let object else { return }
            if image == nil { RoomAssets.log.error("Cannot read the image of a frame") }
            object.photo = image
            self.refreshPhoto(of: object)
            self.setNeedsDisplay()
        }
    }

    nonisolated static func readPhoto(_ path: String) async -> CGImage? {
        RoomTextures.decode(
            CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil), longestSide: 2048)
    }

    private func refreshPhoto(of object: RoomObject) {
        guard let surface = object.content?.findEntity(named: "photo") else { return }
        let size = surface.visualBounds(relativeTo: object.content).extents
        guard size.x > 0, size.y > 0 else { return }
        let aspect = size.x / size.y
        let image = object.photo.flatMap { RoomTextures.filling($0, aspect: aspect) } ?? RoomTextures.print(aspect: aspect)
        guard let texture = RoomTextures.texture(image, .color) else { return }
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(texture: TurntableMaterials.sampled(texture))
        material.metallic = 0.0
        material.roughness = 0.5
        func paint(_ entity: Entity) {
            if var model = entity.components[ModelComponent.self] {
                model.materials = Array(repeating: material, count: max(model.materials.count, 1))
                entity.components.set(model)
            }
            entity.children.forEach(paint)
        }
        paint(surface)
        object.showsPhoto = object.photo != nil
    }

    // MARK: Lamp

    /// The lamp follows the ambience: on at night, off by day. This changes it until the next ambience.
    public func toggleLamp() {
        isLampOn.toggle()
        setNeedsDisplay()
    }

    private func tintLamps() {
        guard lampColor.show(lampFollowsCover ? coverColor : nil, atOnce: reduceMotion || lampProgress == 0) else { return }
        showLight()
        setNeedsDisplay()
    }

    // MARK: Time

    enum Activity {
        case still
        /// Only the shadows of the leaves move.
        case swaying
        /// The record turns; nothing else but the shadows.
        case playing
        case full
    }

    var activity: Activity {
        if isPaused { return .still }
        if settling > 0 || isFading || cameraMove != nil { return .full }
        if state.isPlaying { return .playing }
        return ambience == .day && !reduceMotion ? .swaying : .still
    }

    /// Images per second. The CPU cost is proportional to it: about 0.5 % of a core for each.
    var frameRate: Float {
        switch activity {
        case .still, .swaying: 10
        case .playing: reduceMotion ? 5 : 15
        case .full: 30
        }
    }

    private var isFading: Bool {
        ambienceProgress != ambienceTarget || lampProgress != lampTarget || lampColor.isChanging
    }
    private var ambienceTarget: Double { ambience == .night ? 1 : 0 }
    private var lampTarget: Double { isLampOn ? 1 : 0 }

    func setNeedsDisplay() {
        needsDisplay = true
        if !isPaused { onActivityChange?() }
    }

    func didDraw() { needsDisplay = false }

    func advance(by dt: Double) {
        guard !isPaused, dt > 0 else { return }
        turntable.advance(by: dt, reduceMotion: reduceMotion)
        settling = max(0, settling - dt)
        if isFading {
            ambienceProgress = Self.step(ambienceProgress, ambienceTarget, dt / Self.ambienceDuration)
            // A switched lamp warms up quickly; with the ambience it follows the light of the room.
            let isChangingAmbience = ambienceProgress != ambienceTarget
            lampProgress = Self.step(lampProgress, lampTarget, dt / (isChangingAmbience ? Self.ambienceDuration : 0.35))
            lampColor.advance(by: dt)
            showLight()
        }
        if !reduceMotion, ambienceProgress < 1 { lighting.sway(by: Float(min(dt, 0.2))) }
        if var move = cameraMove {
            move.progress += reduceMotion ? 1 : dt / Self.cameraDuration
            cameraMove = move.progress < 1 ? move : nil
        }
    }

    private static func step(_ value: Double, _ target: Double, _ amount: Double) -> Double {
        value < target ? min(target, value + amount) : max(target, value - amount)
    }

    private func showLight() {
        func smooth(_ t: Double) -> Float { Float(t * t * (3 - 2 * t)) }
        lighting.night = smooth(ambienceProgress)
        for object in objects.values {
            object.lamp?.color = lampColor.value
            object.lamp?.level = smooth(lampProgress)
        }
    }

    /// Ends every transition at once.
    func finishTransitions() {
        ambienceProgress = ambienceTarget
        lampProgress = lampTarget
        lampColor.finish()
        cameraMove = nil
        showLight()
    }

    private func beginCameraMove() {
        cameraMove = (from: shownCamera(aspect: viewAspect), progress: 0)
    }

    func shownCamera(aspect: Float) -> RoomCamera {
        let target = roomCamera(aspect: aspect)
        guard let move = cameraMove else { return target }
        let t = Float(move.progress * move.progress * (3 - 2 * move.progress))
        return RoomCamera(
            position: mix(move.from.position, target.position, t: t),
            orientation: simd_slerp(move.from.orientation, target.orientation, t),
            fieldOfView: move.from.fieldOfView + (target.fieldOfView - move.from.fieldOfView) * t)
    }

    func roomCamera(aspect: Float) -> RoomCamera {
        if let pose = storedLayout.customCamera { return RoomCamera(pose) }
        return Framing.of(framing, in: decor, aspect: aspect).camera(aspect: aspect)
    }

    func poseCamera(aspect: Float) {
        viewAspect = aspect
        let shown = shownCamera(aspect: aspect)
        camera.position = shown.position
        camera.orientation = shown.orientation
        camera.camera.fieldOfViewInDegrees = shown.fieldOfView
    }

    /// Returns when everything asked so far is loaded, or has failed to load.
    public func waitUntilLoaded() async {
        await environmentLoad?.value
        for object in Array(objects.values) { await object.loading?.value }
        for object in Array(objects.values) { await object.photoLoad?.value }
        for slot in slots { await slot.finish() }
    }
}

/// An object of the layout with its entities.
@MainActor
final class RoomObject {
    var placed: PlacedObject
    var descriptor: AssetDescriptor?
    let node = Entity()
    let shadow = ModelEntity()
    var model: RoomModel?
    var loading: Task<Void, Never>?
    var lamp: LampLight?
    var photo: CGImage?
    var photoLoad: Task<Void, Never>?
    var showsPhoto = false
    private(set) var content: Entity?
    private(set) var shape: RoomShape?
    private var shadowShape: ContactShadow.Shape?

    init(_ placed: PlacedObject, _ descriptor: AssetDescriptor?) {
        self.placed = placed
        self.descriptor = descriptor
        shadow.position.y = 0.0012
        node.addChild(shadow)
    }

    func show(_ content: Entity, shape: RoomShape) {
        self.content?.removeFromParent()
        self.content = content
        self.shape = shape
        node.addChild(content)
    }

    func clear() {
        loading?.cancel()
        loading = nil
        content?.removeFromParent()
        content = nil
        shape = nil
        model = nil
        lamp = nil
        setShadow(nil, strength: 0)
    }

    func remove() {
        clear()
        photoLoad?.cancel()
        node.removeFromParent()
    }

    func setShadow(_ shape: ContactShadow.Shape?, strength: Float) {
        guard shape != shadowShape else { return }
        shadowShape = shape
        shadow.model = shape.flatMap(ContactShadow.mesh).map {
            ModelComponent(mesh: $0, materials: [ContactShadow.material(strength: strength)])
        }
    }
}
