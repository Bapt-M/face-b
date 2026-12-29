import Foundation

/// Dimensions in metres. Origin at the centre of the base, Y up, front facing +Z.
enum TurntableGeometry {
    static let plinthSize = SIMD3<Float>(0.45, 0.10, 0.36)
    static let footHeight: Float = 0.017
    static let deckY: Float = 0.10

    static let spindle = SIMD2<Float>(-0.055, 0)
    static let platterRadius: Float = 0.1555
    static let platterBottomY: Float = 0.1035
    static let platterTopY: Float = 0.1225

    static let recordRadius: Float = 0.15
    static let recordBottomY: Float = 0.1240
    static let recordTopY: Float = 0.1260
    static let labelRadius: Float = 0.05

    static let startRadius: Double = 0.146
    static let endRadius: Double = 0.060

    static let pivot = SIMD2<Float>(0.158, -0.100)
    static let pivotY: Float = 0.1455
    /// Pivot to stylus.
    static let armLength: Double = 0.250
    static let headshellOffset: Double = 21 * .pi / 180
    static let raisedPitch: Double = 4.2 * .pi / 180

    static let pivotToSpindle: Double = {
        let d = pivot - spindle
        return Double((d.x * d.x + d.y * d.y).squareRoot())
    }()

    /// Yaw of the arm (0 points to the front, negative swings over the record).
    private static let spindleYaw = atan2(Double(spindle.x - pivot.x), Double(spindle.y - pivot.y))

    static let restYaw = 0.0

    static func yaw(stylusRadius radius: Double) -> Double {
        let c = (armLength * armLength + pivotToSpindle * pivotToSpindle - radius * radius)
            / (2 * armLength * pivotToSpindle)
        return spindleYaw + acos(min(1, max(-1, c)))
    }

    static func stylusRadius(yaw: Double) -> Double {
        let c = cos(yaw - spindleYaw)
        return max(0, armLength * armLength + pivotToSpindle * pivotToSpindle
            - 2 * armLength * pivotToSpindle * c).squareRoot()
    }
}
