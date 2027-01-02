import CoreGraphics
import FaceBCore
import Foundation
import simd

/// Perspective camera with its matrices, independent from the renderer.
struct RoomCamera: Equatable {
    var position: SIMD3<Float>
    var orientation: simd_quatf
    /// Vertical, in degrees.
    var fieldOfView: Float

    init(position: SIMD3<Float>, orientation: simd_quatf, fieldOfView: Float) {
        self.position = position
        self.orientation = orientation
        self.fieldOfView = fieldOfView
    }

    init(_ pose: CameraPose) {
        position = pose.position
        fieldOfView = pose.fieldOfView.isFinite ? min(120, max(5, pose.fieldOfView)) : 30
        orientation = Self.look(along: pose.target - pose.position)
    }

    static func look(along direction: SIMD3<Float>) -> simd_quatf {
        let l = length(direction)
        guard l.isFinite, l > 1e-6 else { return simd_quatf(angle: 0, axis: [0, 1, 0]) }
        let back = -direction / l
        let side = cross(SIMD3<Float>(0, 1, 0), back)
        let right = length(side) > 1e-4 ? normalize(side) : [1, 0, 0]
        return simd_quatf(simd_float3x3(right, cross(back, right), back))
    }

    var forward: SIMD3<Float> { orientation.act([0, 0, -1]) }

    func project(_ point: SIMD3<Float>, _ size: CGSize) -> CGPoint? {
        let p = orientation.inverse.act(point - position)
        guard p.z < -0.01, size.width > 0, size.height > 0 else { return nil }
        let scale = Float(size.height) / 2 / tan(fieldOfView * .pi / 360)
        return CGPoint(
            x: size.width / 2 + CGFloat(p.x / -p.z * scale), y: size.height / 2 - CGFloat(p.y / -p.z * scale))
    }

    func ray(at point: CGPoint, _ size: CGSize) -> Ray {
        let scale = tan(fieldOfView * .pi / 360) / Float(max(size.height, 1)) * 2
        let d = SIMD3(Float(point.x - size.width / 2) * scale, Float(size.height / 2 - point.y) * scale, -1)
        return Ray(origin: position, direction: orientation.act(normalize(d)))
    }
}

/// A viewing angle and the part of the room that must stay visible, whatever the shape of the screen.
struct Framing {
    var yaw: Float
    var pitch: Float
    var fieldOfView: Float
    var low: SIMD3<Float>
    var high: SIMD3<Float>
    /// Fixed place of the viewer, straight in front of the box: its front lower edge lies on the bottom of the screen.
    var viewpoint: SIMD3<Float>?
    /// Camera for a 16:10 screen, used instead of the box.
    var pose: CameraPose?

    /// Fractions of the screen kept free: the menu bar is at the top, the Dock usually at the bottom.
    static let insets = (top: Float(0.07), bottom: Float(0.13), side: Float(0.03))

    static func of(_ framing: CameraFraming, in decor: Decor = .salon, aspect: Float) -> Framing {
        if decor == .desk { return desk(framing, aspect: aspect) }
        let isPortrait = aspect < 1
        switch framing {
        case .wide:
            return isPortrait
                ? Framing(yaw: 5, pitch: -7, fieldOfView: 36, low: [-1.40, 0, 0], high: [1.30, 1.95, 0.55])
                : Framing(yaw: 5, pitch: -7, fieldOfView: 30, low: [-2.02, 0.02, 0.1], high: [2.26, 1.98, 0.6])
        case .mid:
            return Framing(
                yaw: 4, pitch: -11, fieldOfView: 28, low: [-1.20, 0.45, 0.1], high: [1.20, 1.50, 0.5])
        case .close:
            return Framing(
                yaw: 3, pitch: -19, fieldOfView: 26, low: [-0.94, 0.62, 0.1], high: [0.40, 1.22, 0.5])
        case .near:
            return near(CameraPose(position: [-0.45, 1.47, 1.636], target: [-0.45, 0.70, 0], fieldOfView: 28.5))
        case .television:
            // Seen from a sofa, 3.5 m in front of the sideboard and 1.3 m high. Its doors stay hidden below the screen.
            return Framing(
                yaw: 0, pitch: 0, fieldOfView: 26, low: [-1.222, 0.68, 0.04], high: [1.222, 0.98, 0.561],
                viewpoint: [0, 1.3, 4.061])
        }
    }

    private static func desk(_ framing: CameraFraming, aspect: Float) -> Framing {
        switch framing {
        case .wide:
            aspect < 1
                ? Framing(yaw: 5, pitch: -9, fieldOfView: 36, low: [-0.85, 0, 0], high: [0.85, 1.75, 0.95])
                : Framing(yaw: 5, pitch: -9, fieldOfView: 30, low: [-1.25, 0.02, 0.1], high: [1.25, 1.75, 0.95])
        case .mid:
            Framing(yaw: 4, pitch: -13, fieldOfView: 28, low: [-0.95, 0.60, 0.1], high: [0.95, 1.50, 0.6])
        case .close:
            Framing(yaw: 3, pitch: -19, fieldOfView: 26, low: [-0.64, 0.72, 0.1], high: [0.70, 1.14, 0.6])
        case .near:
            near(CameraPose(position: [0, 1.53, 1.956], target: [0, 0.76, 0], fieldOfView: 28.5))
        case .television:
            Framing(
                yaw: 0, pitch: 0, fieldOfView: 26, low: [-1.2, 0.74, 0.04], high: [1.2, 1.1, 0.95],
                viewpoint: [0, 1.36, 4.45])
        }
    }

    private static func near(_ pose: CameraPose) -> Framing {
        Framing(yaw: 0, pitch: 0, fieldOfView: pose.fieldOfView, low: .zero, high: .zero, pose: pose)
    }

    /// The closest camera that shows the whole box inside the insets.
    func camera(aspect: Float) -> RoomCamera {
        if let pose {
            // Wider screens lose a strip above and below, narrow ones see more of both.
            var camera = RoomCamera(pose)
            let zoom = aspect > 1.6 ? 1.6 / aspect : max(1, 1.3 / max(aspect, 0.1))
            camera.fieldOfView = atan(tan(pose.fieldOfView * .pi / 360) * zoom) * 360 / .pi
            return camera
        }
        if let viewpoint { return camera(from: viewpoint, aspect: aspect) }
        let orientation = simd_quatf(angle: yaw * .pi / 180, axis: [0, 1, 0])
            * simd_quatf(angle: pitch * .pi / 180, axis: [1, 0, 0])
        let points = (0..<8).map { i in
            orientation.inverse.act(SIMD3(
                i & 1 == 0 ? low.x : high.x, i & 2 == 0 ? low.y : high.y, i & 4 == 0 ? low.z : high.z))
        }
        let tanY = tan(fieldOfView * .pi / 360), tanX = tanY * max(aspect, 0.1)
        let (kx, kt, kb) = (
            tanX * (1 - 2 * Self.insets.side), tanY * (1 - 2 * Self.insets.top), tanY * (1 - 2 * Self.insets.bottom))
        // In view axes, a point is visible when x - cx <= kx * (cz - z), and so on for each side.
        let right = points.map { $0.x + kx * $0.z }.max()!, left = points.map { $0.x - kx * $0.z }.min()!
        let up = points.map { $0.y + kt * $0.z }.max()!, down = points.map { $0.y - kb * $0.z }.min()!
        let z = max((right - left) / (2 * kx), (up - down) / (kt + kb))
        let x = ((right - kx * z) + (left + kx * z)) / 2
        let y = ((up - kt * z) + (down + kb * z)) / 2
        return RoomCamera(
            position: orientation.act([x, y, z]), orientation: orientation, fieldOfView: fieldOfView)
    }

    /// Zooms on the width of the front edge, then tilts until that edge is on the bottom of the screen.
    private func camera(from eye: SIMD3<Float>, aspect: Float) -> RoomCamera {
        let (drop, away) = (eye.y - low.y, eye.z - high.z)
        let sine = (high.x - low.x) / 2 / ((1 - 2 * Self.insets.side) * max(aspect, 0.1) * hypot(drop, away))
        let half = asin(min(sine, 0.8))
        return RoomCamera(
            position: eye, orientation: simd_quatf(angle: half - atan2(drop, away), axis: [1, 0, 0]),
            fieldOfView: half * 360 / .pi)
    }
}
