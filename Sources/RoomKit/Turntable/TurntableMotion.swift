import FaceBCore
import Foundation

/// Platter speed and tonearm choreography, without any rendering.
struct TurntableMotion: Sendable {
    enum ArmPhase: Sendable, Equatable {
        case resting
        case lifting
        case swinging
        case lowering
        /// Stylus in the groove, following the playback position.
        case tracking
    }

    /// 33 1/3 rpm, in degrees per second.
    static let nominalSpeed = 200.0
    static let spinUpDuration = 1.0
    static let slowDownDuration = 1.5
    static let liftDuration = 0.55
    static let lowerDuration = 0.95
    /// Arm height while it sits on its rest, on the same scale as `lift`.
    static let restLift = 0.4

    /// A gap larger than this (radians) lifts the arm instead of sliding it across the record.
    private static let jumpThreshold = 0.8 * Double.pi / 180
    private static let trackingTimeConstant = 0.12

    /// Clockwise rotation seen from above, in degrees, within 0..<360.
    private(set) var platterAngle = 0.0
    /// Degrees per second.
    private(set) var platterSpeed = 0.0
    private(set) var armPhase = ArmPhase.resting
    private(set) var armYaw = TurntableGeometry.restYaw

    /// 0 when the stylus touches the record, 1 when fully raised.
    var lift: Double { Self.ease(rawLift) }

    var stylusRadius: Double { TurntableGeometry.stylusRadius(yaw: armYaw) }

    var isSpinning: Bool { state.isPlaying && state.track != nil }

    private var state = PlaybackState(timestamp: .distantPast)
    private var clock = Date.distantPast
    /// True once playback has started, until the track goes away.
    private var isEngaged = false
    private var rawLift = Self.inverseEase(Self.restLift)
    private var goalYaw = TurntableGeometry.restYaw
    private var swingStart = TurntableGeometry.restYaw
    private var swingElapsed = 0.0
    private var swingDuration = 1.0

    init() {}

    mutating func apply(_ state: PlaybackState, at date: Date) {
        self.state = state
        clock = date
        if state.track == nil {
            isEngaged = false
        } else if state.isPlaying {
            isEngaged = true
        }
    }

    mutating func advance(by dt: TimeInterval, reduceMotion: Bool = false) {
        guard dt.isFinite, dt >= 0 else { return }
        clock = clock.addingTimeInterval(dt)

        let goal = targetYaw()
        if reduceMotion {
            platterSpeed = 0
            settle(at: goal)
        } else {
            advancePlatter(by: dt)
            advanceArm(by: dt, goal: goal)
        }
        goalYaw = goal
    }

    /// Stylus radius for a playback position. The middle of the record when the duration is unknown.
    static func grooveRadius(position: TimeInterval, duration: TimeInterval?) -> Double {
        let start = TurntableGeometry.startRadius
        let end = TurntableGeometry.endRadius
        guard let duration, duration.isFinite, duration > 0, position.isFinite else { return (start + end) / 2 }
        return start + (end - start) * min(1, max(0, position / duration))
    }

    private func targetYaw() -> Double {
        guard isEngaged else { return TurntableGeometry.restYaw }
        let radius = Self.grooveRadius(position: state.position(at: clock), duration: state.track?.duration)
        return TurntableGeometry.yaw(stylusRadius: radius)
    }

    // Constant acceleration, integrated exactly so that any dt gives the same result.
    private mutating func advancePlatter(by dt: TimeInterval) {
        let target = isSpinning ? Self.nominalSpeed : 0
        let acceleration = target > platterSpeed
            ? Self.nominalSpeed / Self.spinUpDuration
            : -Self.nominalSpeed / Self.slowDownDuration
        let ramp = min(dt, (target - platterSpeed) / acceleration)
        var travelled = platterSpeed * ramp + 0.5 * acceleration * ramp * ramp
        platterSpeed = ramp < dt ? target : platterSpeed + acceleration * ramp
        travelled += platterSpeed * (dt - ramp)
        platterAngle = (platterAngle + travelled).truncatingRemainder(dividingBy: 360)
    }

    private mutating func advanceArm(by dt: TimeInterval, goal: Double) {
        let jumped = abs(goal - goalYaw) > Self.jumpThreshold
        if jumped {
            switch armPhase {
            case .swinging: beginSwing(to: goal)
            case .lowering: armPhase = .lifting
            case .resting, .lifting, .tracking: break
            }
        }

        var remaining = dt
        while true {
            switch armPhase {
            case .resting:
                guard isEngaged else { return }
                armPhase = .lifting

            case .tracking:
                guard isEngaged, abs(goal - armYaw) <= Self.jumpThreshold else {
                    armPhase = .lifting
                    continue
                }
                armYaw = goal + (armYaw - goal) * exp(-remaining / Self.trackingTimeConstant)
                return

            case .lifting:
                guard moveLift(to: 1, duration: Self.liftDuration, remaining: &remaining) else { return }
                beginSwing(to: goal)
                armPhase = .swinging

            case .swinging:
                let step = min(remaining, swingDuration - swingElapsed)
                swingElapsed += step
                remaining -= step
                armYaw = swingStart + (goal - swingStart) * Self.ease(swingElapsed / swingDuration)
                guard swingElapsed >= swingDuration else { return }
                armPhase = .lowering

            case .lowering:
                armYaw = goal
                let floor = isEngaged ? 0 : Self.inverseEase(Self.restLift)
                guard moveLift(to: floor, duration: Self.lowerDuration, remaining: &remaining) else { return }
                armPhase = isEngaged ? .tracking : .resting
            }
        }
    }

    private mutating func beginSwing(to goal: Double) {
        swingStart = armYaw
        swingElapsed = 0
        swingDuration = 0.45 + 2.2 * abs(goal - armYaw)
    }

    /// Returns true once the target height is reached.
    private mutating func moveLift(to target: Double, duration: Double, remaining: inout Double) -> Bool {
        let needed = abs(target - rawLift) * duration
        guard needed > remaining else {
            rawLift = target
            remaining -= needed
            return true
        }
        rawLift += (target > rawLift ? 1 : -1) * remaining / duration
        remaining = 0
        return false
    }

    private mutating func settle(at goal: Double) {
        armYaw = goal
        rawLift = isEngaged ? 0 : Self.inverseEase(Self.restLift)
        armPhase = isEngaged ? .tracking : .resting
    }

    private static func ease(_ t: Double) -> Double {
        let t = min(1, max(0, t))
        return t * t * (3 - 2 * t)
    }

    private static func inverseEase(_ value: Double) -> Double {
        0.5 - sin(asin(1 - 2 * value) / 3)
    }
}
