import CoreGraphics
import FaceBCore
import Foundation
import ImageIO
import Observation
import RoomKit
import simd

/// Everything the editor does, without its views.
@MainActor
@Observable
public final class EditorModel {
    static let historyLimit = 100
    static let photoSizeLimit = 50_000_000

    public private(set) var layout: RoomLayout
    public private(set) var catalog: [AssetDescriptor]
    /// The view frames it. The outline of the scene is not used: it blots foliage.
    public var selection: UUID?
    /// Shown to the user in an alert.
    public var errorMessage: String?
    /// Point of view while looking around. It is only saved by `keepView()`.
    public private(set) var orbitCamera: CameraPose?

    /// Grows when a model has finished loading.
    private(set) var loadCount = 0
    /// Size of the 3D view, so that new objects appear inside it.
    @ObservationIgnored var viewSize = CGSize.zero

    public let scene: RoomScene
    private let store: LayoutStore
    private let library: ImportLibrary
    private let saveDelay: Duration
    private let onChange: @MainActor (RoomLayout, [AssetDescriptor]) -> Void

    private var past: [RoomLayout] = []
    private var future: [RoomLayout] = []
    private var saveTask: Task<Void, Never>?
    private var isDirty = false
    private var gesture: Gesture?
    private var drag: (id: UUID, start: CGPoint, anchor: CGPoint)?
    private var lastKey: (name: String, time: Date)?

    /// What was true when a continuous change began.
    private struct Gesture {
        var layout: RoomLayout
        var tops: [SupportTop]
    }

    public init(
        scene: RoomScene, store: LayoutStore, directory: URL = defaultStorageDirectory,
        saveDelay: Duration = .milliseconds(500),
        onChange: @escaping @MainActor (RoomLayout, [AssetDescriptor]) -> Void = { _, _ in }
    ) {
        self.scene = scene
        self.store = store
        self.saveDelay = saveDelay
        self.onChange = onChange
        library = ImportLibrary(directory: directory)
        catalog = EditorCatalog.descriptors(directory: directory)
        var loaded = RoomScene.resolved(store.load())
        // The turntable, the sleeves and the furniture under them are always there.
        let protected = RoomAssets.protectedIDs(in: loaded.decor)
        let present = Set(loaded.objects.map(\.assetID))
        let ids = Set(loaded.objects.map(\.id))
        loaded.objects += RoomScene.defaultLayout(loaded.decor).objects.filter {
            protected.contains($0.assetID) && !present.contains($0.assetID) && !ids.contains($0.id)
        }
        layout = loaded
        scene.catalog = catalog
        scene.transparentBackground = false
        scene.layout = loaded
        scene.highlightedObject = nil
        noteLoading()
    }

    private func noteLoading() {
        Task { [weak self, scene] in
            await scene.waitUntilLoaded()
            self?.loadCount += 1
        }
    }

    // MARK: Questions

    public var canUndo: Bool { !past.isEmpty }
    public var canRedo: Bool { !future.isEmpty }

    public var selected: PlacedObject? { selection.flatMap(object) }

    public func object(_ id: UUID) -> PlacedObject? { layout.objects.first { $0.id == id } }

    public func descriptor(_ assetID: String) -> AssetDescriptor? { catalog.first { $0.id == assetID } }

    public func name(of object: PlacedObject) -> String {
        EditorCatalog.builtInNames[object.assetID] ?? descriptor(object.assetID)?.name ?? "Objet inconnu"
    }

    private var protectedIDs: Set<String> { RoomAssets.protectedIDs(in: layout.decor) }

    public func canRemove(_ id: UUID) -> Bool {
        object(id).map { !protectedIDs.contains($0.assetID) } ?? false
    }

    /// True when the model of an object is no longer on disk.
    public func isMissing(_ assetID: String) -> Bool {
        if RoomAssets.reservedIDs.contains(assetID) { return false }
        guard let descriptor = descriptor(assetID) else { return true }
        return !FileManager.default.fileExists(atPath: RoomAssets.url(for: descriptor).path)
    }

    /// Objects offered for adding, by category. The protected ones exist once.
    var shelves: [(category: String, items: [AssetDescriptor])] {
        let items = catalog.filter { !protectedIDs.contains($0.id) }
        let others = items.map(\.category).filter { !EditorCatalog.categories.contains($0) }
        return (EditorCatalog.categories + Set(others).sorted()).compactMap { category in
            let found = items.filter { $0.category == category }
            return found.isEmpty ? nil : (category, found)
        }
    }

    // MARK: Adding and removing

    public func add(_ assetID: String) async {
        guard !protectedIDs.contains(assetID), let descriptor = descriptor(assetID) else { return }
        let bounds: ObjectBounds
        do {
            bounds = try await RoomScene.bounds(of: descriptor)
        } catch {
            errorMessage = "Impossible de charger « \(descriptor.name) ». Le fichier a peut-être été supprimé."
            return
        }
        await scene.waitUntilLoaded()
        endGesture()
        var object = PlacedObject(assetID: assetID, position: .zero, support: descriptor.support)
        object.position = freePosition(for: object, bounds)
        var changed = layout
        changed.objects.append(object)
        commit(changed)
        selection = object.id
        noteLoading()
    }

    public func remove(_ id: UUID) {
        endGesture()
        guard canRemove(id), let removed = object(id) else { return }
        let tops = scene.supportTops
        let carried = riders(of: removed, in: layout, tops)
        var changed = layout
        changed.objects.removeAll { $0.id == id }
        // What stood on it goes to the closest other top.
        for i in changed.objects.indices where carried.contains(changed.objects[i].id) {
            var object = changed.objects[i]
            let p = SIMD2(object.position.x, object.position.z)
            let others = tops.filter { $0.id != id }
            if let top = others.min(by: { Placement.distance(p, to: $0) < Placement.distance(p, to: $1) }),
                let bounds = scene.bounds(of: object.id)
            {
                let q = Placement.on(top, p, footprint: footprint(object, bounds))
                object.position = [q.x, top.height + lift(object, bounds), q.y]
                changed.objects[i] = object
            }
        }
        commit(changed)
        if selection == id { selection = nil }
    }

    // MARK: Moving, turning, resizing

    /// Starts a continuous change: it will be undone in one step.
    public func beginGesture() {
        endGesture()
        gesture = Gesture(layout: layout, tops: scene.supportTops)
    }

    public func endGesture() {
        drag = nil
        guard let gesture else { return }
        self.gesture = nil
        if gesture.layout != layout { push(gesture.layout) }
    }

    /// Moves an object to the closest allowed place. What stands on it follows.
    public func move(_ id: UUID, to position: SIMD3<Float>) {
        transform(id) { $0.position = position }
    }

    public func setRotation(_ id: UUID, degrees: Float) {
        guard degrees.isFinite, object(id)?.support != .wall else { return }
        var wrapped = degrees.truncatingRemainder(dividingBy: 360)
        if wrapped > 180 { wrapped -= 360 }
        if wrapped < -180 { wrapped += 360 }
        transform(id) { $0.rotationY = wrapped * .pi / 180 }
    }

    public func setScale(_ id: UUID, _ scale: Float) {
        guard scale.isFinite else { return }
        transform(id) {
            $0.scale = Placement.clamp(scale, Placement.scaleLimits.lowerBound, Placement.scaleLimits.upperBound)
        }
    }

    private func transform(_ id: UUID, _ change: (inout PlacedObject) -> Void) {
        let base = gesture?.layout ?? layout
        let tops = gesture?.tops ?? scene.supportTops
        guard let index = base.objects.firstIndex(where: { $0.id == id }) else { return }
        let old = base.objects[index]
        var new = old
        change(&new)
        guard new != old else {
            if gesture != nil, base != layout { apply(base) }
            return
        }
        let bounds = scene.bounds(of: id) ?? ObjectBounds(low: .zero, high: .zero)
        new = constrained(new, from: old, bounds, tops)

        var result = base
        result.objects[index] = new
        let carried = riders(of: old, in: base, tops)
        if let top = tops.first(where: { $0.id == id }), !carried.isEmpty {
            let ratio = effectiveScale(new) / effectiveScale(old)
            let angle = new.rotationY - old.rotationY
            let height = new.position.y + (top.height - old.position.y) * ratio
            for i in result.objects.indices where carried.contains(result.objects[i].id) {
                var rider = result.objects[i]
                let offset = SIMD2(rider.position.x - old.position.x, rider.position.z - old.position.z)
                let turned = Placement.turn(offset * ratio, by: angle)
                rider.position = [
                    new.position.x + turned.x, height + (rider.position.y - top.height),
                    new.position.z + turned.y,
                ]
                rider.rotationY += angle
                result.objects[i] = rider
            }
        }
        if gesture != nil { apply(result) } else { commit(result) }
    }

    private func constrained(
        _ new: PlacedObject, from old: PlacedObject, _ bounds: ObjectBounds, _ tops: [SupportTop]
    ) -> PlacedObject {
        var result = new
        let scale = effectiveScale(new)
        // Turning or resizing applies the limits in full.
        let isSameShape = new.rotationY == old.rotationY && new.scale == old.scale
        func allowed(
            _ wanted: SIMD2<Float>, _ before: SIMD2<Float>, _ limit: (SIMD2<Float>) -> SIMD2<Float>
        ) -> SIMD2<Float> {
            let kept = limit(wanted)
            guard isSameShape else { return kept }
            return Placement.relaxed(kept, wanted: wanted, old: before, oldAllowed: limit(before))
        }
        switch new.support {
        case .floor:
            let feet = footprint(new, bounds)
            let p = allowed([new.position.x, new.position.z], [old.position.x, old.position.z]) {
                Placement.onFloor($0, footprint: feet)
            }
            result.position = [p.x, lift(new, bounds), p.y]
        case .wall:
            let p = allowed([new.position.x, new.position.y], [old.position.x, old.position.y]) {
                Placement.onWall($0, bounds, scale: scale)
            }
            let z = isImported(new) ? -bounds.low.z * scale : 0
            result.position = [p.x, p.y, z]
        case .furniture:
            let p = SIMD2(new.position.x, new.position.z)
            let before = SIMD2(old.position.x, old.position.z)
            // The top asked for by the height, else the one the object is on.
            let wanted = new.position.y == old.position.y
                ? old.position.y - lift(old, bounds) : new.position.y - lift(new, bounds)
            let others = tops.filter { $0.id != new.id }
            func cost(_ top: SupportTop) -> Float {
                Placement.distance(p, to: top) + abs(top.height - wanted) * 10
            }
            guard let top = others.min(by: { cost($0) < cost($1) }) else { return old }
            // The clamp grips edges, so its footprint may hang out.
            let feet = new.assetID == Placement.clampLampID ? [] : footprint(new, bounds)
            var q = Placement.on(top, p, footprint: feet)
            if Placement.distance(before, to: top) < 0.001 {
                q = allowed(p, before) { Placement.on(top, $0, footprint: feet) }
            }
            result.position = [q.x, top.height + lift(new, bounds), q.y]
        }
        return result
    }

    /// Objects standing on top of this one.
    private func riders(of object: PlacedObject, in layout: RoomLayout, _ tops: [SupportTop]) -> Set<UUID> {
        guard let top = tops.first(where: { $0.id == object.id }) else { return [] }
        return Set(
            layout.objects.filter {
                $0.id != object.id && $0.support == .furniture && $0.position.y > top.height - 0.3
                    && $0.position.y < top.height + 0.3
                    && Placement.distance([$0.position.x, $0.position.z], to: top) < 0.03
            }.map(\.id))
    }

    private func isImported(_ object: PlacedObject) -> Bool {
        descriptor(object.assetID)?.category == EditorCatalog.importCategory
    }

    private func effectiveScale(_ object: PlacedObject) -> Float {
        RoomAssets.effectiveScale(of: object, descriptor(object.assetID))
    }

    private func lift(_ object: PlacedObject, _ bounds: ObjectBounds) -> Float {
        Placement.lift(object.assetID, imported: isImported(object), bounds, scale: effectiveScale(object))
    }

    private func footprint(_ object: PlacedObject, _ bounds: ObjectBounds) -> [SIMD2<Float>] {
        Placement.footprint(bounds, scale: effectiveScale(object), rotation: object.rotationY)
    }

    /// A place with as little overlap as possible, in the part of the room that is usually in view.
    private func freePosition(for object: PlacedObject, _ bounds: ObjectBounds) -> SIMD3<Float> {
        let scale = effectiveScale(object)
        let radius = max(bounds.high.x - bounds.low.x, bounds.high.z - bounds.low.z) * scale / 2
        let others = layout.objects.filter { $0.support == object.support }
        func room(_ p: SIMD3<Float>) -> Float {
            var smallest = Float.infinity
            for other in others {
                var size: Float = 0
                if let found = scene.bounds(of: other.id) {
                    let across = found.high.x - found.low.x
                    let along = other.support == .wall ? found.high.y - found.low.y : found.high.z - found.low.z
                    size = max(across, along) * effectiveScale(other) / 2
                }
                smallest = min(smallest, simd_distance(p, other.position) - size - radius)
            }
            return smallest
        }
        var candidates: [SIMD3<Float>] = []
        switch object.support {
        case .floor:
            let feet = footprint(object, bounds), height = lift(object, bounds)
            for z: Float in [1.25, 1.8] {
                for x: Float in [-1.3, 1.3, -0.6, 0.6, 0, -2.1, 2.1] {
                    let p = Placement.onFloor([x, z], footprint: feet)
                    candidates.append([p.x, height, p.y])
                }
            }
        case .wall:
            let z = isImported(object) ? -bounds.low.z * scale : 0
            for y: Float in [1.45, 2.05] {
                for x: Float in [-0.75, 1.35, -1.6, 0.35, 2.1] {
                    let p = Placement.onWall([x, y], bounds, scale: scale)
                    candidates.append([p.x, p.y, z])
                }
            }
        case .furniture:
            let feet = object.assetID == Placement.clampLampID ? [] : footprint(object, bounds)
            let height = lift(object, bounds)
            for top in scene.supportTops {
                for t: Float in [0.62, 0.3, 0.8, 0.12, 0.92, 0.45] {
                    let across: SIMD2<Float> = top.corners[0] + (top.corners[1] - top.corners[0]) * t
                    let back: SIMD2<Float> = across + (top.corners[3] - top.corners[0]) * Float(0.55)
                    let p = Placement.on(top, back, footprint: feet)
                    candidates.append([p.x, top.height + height, p.y])
                }
            }
        }
        if viewSize.width > 160, viewSize.height > 160 {
            let safe = CGRect(origin: .zero, size: viewSize).insetBy(dx: 70, dy: 50)
            let middle = (bounds.low.y + bounds.high.y) / 2 * scale
            let inView = candidates.filter {
                scene.screenPoint(of: $0 + [0, middle, 0], viewSize: viewSize).map(safe.contains) ?? false
            }
            if !inView.isEmpty { candidates = inView }
        }
        return candidates.first { room($0) >= 0 }
            ?? candidates.max { room($0) < room($1) }
            ?? [0, lift(object, bounds), 1]
    }

    // MARK: Keyboard

    /// `right` and `away` are steps as seen on screen. On the wall, `away` goes up.
    public func nudge(right: Float, away: Float) {
        guard let object = selected else { return }
        var position = object.position
        if object.support == .wall {
            position.x += right
            position.y += away
        } else {
            // The closest axis of the room to the direction of the view.
            var forward = SIMD2<Float>(0, -1)
            if let camera = orbitCamera ?? layout.customCamera {
                let d = SIMD2(camera.target.x - camera.position.x, camera.target.z - camera.position.z)
                if abs(d.x) > abs(d.y) { forward = [d.x < 0 ? -1 : 1, 0] } else if d.y > 0 { forward = [0, 1] }
            }
            let side = SIMD2(-forward.y, forward.x)
            let step = forward * away + side * right
            position.x += step.x
            position.z += step.y
        }
        repeating("move \(object.id)") { move(object.id, to: position) }
    }

    public func rotateSelection(by degrees: Float) {
        guard let object = selected else { return }
        repeating("turn \(object.id)") { setRotation(object.id, degrees: object.rotationY * 180 / .pi + degrees) }
    }

    public func scaleSelection(by factor: Float) {
        guard let object = selected else { return }
        repeating("size \(object.id)") { setScale(object.id, object.scale * factor) }
    }

    public func removeSelection() {
        if let selection { remove(selection) }
    }

    /// Repeated key presses on the same thing are undone together.
    private func repeating(_ name: String, _ change: () -> Void) {
        endGesture()
        let now = Date()
        let isRepeat = lastKey.map { $0.name == name && now.timeIntervalSince($0.time) < 0.8 } ?? false
        let count = past.count, before = layout
        change()
        guard layout != before else { return }
        if isRepeat, past.count > count || count == Self.historyLimit { past.removeLast() }
        lastKey = (name, now)
    }

    // MARK: Dragging

    public func beginDrag(_ id: UUID, at point: CGPoint, viewSize: CGSize) {
        beginGesture()
        selection = id
        guard let object = object(id), let bounds = scene.bounds(of: id) else { return }
        // The pointer drags the point where the object touches its support.
        var contact = object.position
        if object.support != .wall { contact.y -= lift(object, bounds) }
        guard let anchor = scene.screenPoint(of: contact, viewSize: viewSize) else { return }
        drag = (id, point, anchor)
    }

    public func drag(to point: CGPoint, viewSize: CGSize) {
        guard let drag, let gesture, let old = gesture.layout.objects.first(where: { $0.id == drag.id }),
            let bounds = scene.bounds(of: drag.id)
        else { return }
        let target = CGPoint(
            x: drag.anchor.x + point.x - drag.start.x, y: drag.anchor.y + point.y - drag.start.y)
        var position = scene.position(at: target, viewSize: viewSize, on: old.support, excluding: drag.id)
        if position == nil {
            // Off the support: slide along its edge.
            let ray = scene.ray(at: target, viewSize: viewSize)
            let axis = old.support == .wall ? 2 : 1
            let plane = old.support == .wall ? 0 : old.position.y - lift(old, bounds)
            let t = (plane - ray.origin[axis]) / ray.direction[axis]
            if t.isFinite, t > 0 { position = ray.origin + ray.direction * t }
        }
        guard var found = position else { return }
        if old.support != .wall { found.y += lift(old, bounds) }
        move(drag.id, to: found)
    }

    // MARK: History

    public func undo() {
        endGesture()
        guard let previous = past.popLast() else { return }
        future.append(layout)
        lastKey = nil
        apply(previous)
    }

    public func redo() {
        endGesture()
        guard let next = future.popLast() else { return }
        past.append(layout)
        lastKey = nil
        apply(next)
    }

    private func push(_ previous: RoomLayout) {
        past.append(previous)
        if past.count > Self.historyLimit { past.removeFirst() }
        future = []
        lastKey = nil
    }

    private func commit(_ new: RoomLayout) {
        guard new != layout else { return }
        push(layout)
        apply(new)
    }

    private func apply(_ new: RoomLayout) {
        layout = new
        if let selection, !new.objects.contains(where: { $0.id == selection }) { self.selection = nil }
        show()
        onChange(layout, catalog)
        scheduleSave()
    }

    private func show() {
        var shown = layout
        if let orbitCamera { shown.customCamera = orbitCamera }
        scene.layout = shown
    }

    // MARK: Saving

    private func scheduleSave() {
        isDirty = true
        saveTask?.cancel()
        saveTask = Task { [weak self, saveDelay] in
            try? await Task.sleep(for: saveDelay)
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }

    /// Saves at once what is waiting. Call it before closing.
    public func flush() {
        endGesture()
        saveTask?.cancel()
        if isDirty { save() }
    }

    private func save() {
        do {
            try store.save(layout)
            isDirty = false
        } catch {
            errorMessage = "La pièce n'a pas pu être enregistrée. \(error.localizedDescription)"
        }
    }

    // MARK: Camera

    public func orbit(by delta: CGSize, viewSize: CGSize) {
        adjustCamera(viewSize) { distance, yaw, pitch in
            yaw -= Float(delta.width) * 0.005
            pitch += Float(delta.height) * 0.005
        }
    }

    /// A factor above 1 comes closer.
    public func zoom(by factor: Float, viewSize: CGSize) {
        guard factor > 0, factor.isFinite else { return }
        adjustCamera(viewSize) { distance, _, _ in distance /= factor }
    }

    private func adjustCamera(_ viewSize: CGSize, _ change: (inout Float, inout Float, inout Float) -> Void) {
        guard viewSize.width > 0, viewSize.height > 0 else { return }
        var pose = orbitCamera ?? scene.cameraPose(viewSize: viewSize)
        let offset = pose.position - pose.target
        var distance = length(offset)
        guard distance > 0 else { return }
        var yaw = atan2(offset.x, offset.z), pitch = asin(offset.y / distance)
        let start = distance
        change(&distance, &yaw, &pitch)
        // Stay in front of the wall and above the floor.
        yaw = Placement.clamp(yaw, -1.2, 1.2)
        pitch = Placement.clamp(pitch, -0.1, 1.1)
        distance = Placement.clamp(distance, min(start, 0.8), max(start, 9))
        pose.position = pose.target + distance * SIMD3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch))
        pose.position.y = max(pose.position.y, 0.15)
        orbitCamera = pose
        show()
    }

    public func keepView() {
        guard let orbitCamera else { return }
        endGesture()
        self.orbitCamera = nil
        var changed = layout
        changed.customCamera = orbitCamera
        if changed == layout { show() } else { commit(changed) }
    }

    public func useDefaultFraming() {
        endGesture()
        orbitCamera = nil
        var changed = layout
        changed.customCamera = nil
        if changed == layout { show() } else { commit(changed) }
    }

    // MARK: Decor, photo, imports

    /// The default room. The frames that stay keep their image.
    public func resetDecor() {
        endGesture()
        orbitCamera = nil
        var changed = RoomScene.defaultLayout(layout.decor)
        for i in changed.objects.indices {
            changed.objects[i].photoPath = layout.objects.first { $0.id == changed.objects[i].id }?.photoPath
        }
        selection = nil
        if changed == layout { show() } else { commit(changed) }
    }

    public func isFrame(_ object: PlacedObject) -> Bool { descriptor(object.assetID)?.isFrame == true }

    /// Copies the picture, so that moving the original does not empty the frame.
    public func setPhoto(_ source: URL, for id: UUID) {
        guard layout.objects.contains(where: { $0.id == id }) else { return }
        let manager = FileManager.default
        let values = try? source.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values?.isRegularFile == true, values?.fileSize ?? .max <= Self.photoSizeLimit,
            let image = CGImageSourceCreateWithURL(source as CFURL, nil), CGImageSourceGetCount(image) > 0,
            CGImageSourceCopyPropertiesAtIndex(image, 0, nil) != nil
        else {
            errorMessage = "Cette image ne peut pas être utilisée. Choisissez une image de moins de 50 Mo."
            return
        }
        let folder = library.directory.appendingPathComponent("photos", isDirectory: true)
        let copy = folder.appendingPathComponent(UUID().uuidString).appendingPathExtension(source.pathExtension)
        do {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            try manager.copyItem(at: source, to: copy)
        } catch {
            errorMessage = "L'image n'a pas pu être copiée. \(error.localizedDescription)"
            return
        }
        show(photo: copy.path, in: id)
    }

    public func clearPhoto(of id: UUID) { show(photo: nil, in: id) }

    private func show(photo path: String?, in id: UUID) {
        endGesture()
        var changed = layout
        guard let i = changed.objects.firstIndex(where: { $0.id == id }), changed.objects[i].photoPath != path
        else { return }
        changed.objects[i].photoPath = path
        commit(changed)
    }

    /// Adds a model to the catalogue and puts one in the room.
    public func importModel(_ source: URL, name: String, support: Support) async throws {
        let descriptor = try await library.add(source, name: name, support: support)
        catalog.append(descriptor)
        scene.catalog = catalog
        onChange(layout, catalog)
        await add(descriptor.id)
    }
}
