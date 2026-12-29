import FaceBCore
import Foundation
import Testing

@testable import RoomKit

private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

private func playing(
    _ id: String = "a", elapsed: TimeInterval = 0, duration: TimeInterval? = 200, isPlaying: Bool = true,
    at date: Date = start
) -> PlaybackState {
    PlaybackState(
        track: Track(id: id, title: id, artist: "", album: "", duration: duration, sourceBundleID: "test"),
        isPlaying: isPlaying, elapsed: elapsed, timestamp: date)
}

private struct Rig {
    var motion = TurntableMotion()
    var now = start

    mutating func apply(_ state: PlaybackState) { motion.apply(state, at: now) }

    mutating func run(_ seconds: Double, step: Double = 1.0 / 60, _ check: (TurntableMotion) -> Void = { _ in }) {
        for _ in 0..<Int((seconds / step).rounded()) {
            motion.advance(by: step)
            now += step
            check(motion)
        }
    }
}

private func close(_ a: Double, _ b: Double, _ tolerance: Double) -> Bool { abs(a - b) <= tolerance }

@Suite struct TurntableMotionTests {
    @Test func runsAtThirtyThreeAndAThird() {
        var rig = Rig()
        rig.apply(playing())
        rig.run(3)
        #expect(rig.motion.platterSpeed == 200)
        let before = rig.motion.platterAngle
        rig.run(0.5)
        let turned = (rig.motion.platterAngle - before + 360).truncatingRemainder(dividingBy: 360)
        #expect(close(turned, 100, 1e-6))
    }

    @Test func spinsUpInOneSecondAndStopsInOneAndAHalf() {
        var rig = Rig()
        rig.apply(playing())
        rig.run(0.5)
        #expect(close(rig.motion.platterSpeed, 100, 1e-6))
        rig.run(0.6)
        #expect(rig.motion.platterSpeed == 200)

        rig.apply(playing(elapsed: 1.1, isPlaying: false, at: rig.now))
        rig.run(0.75)
        #expect(close(rig.motion.platterSpeed, 100, 1e-6))
        rig.run(0.8)
        #expect(rig.motion.platterSpeed == 0)
        let stopped = rig.motion.platterAngle
        rig.run(1)
        #expect(rig.motion.platterAngle == stopped)
    }

    @Test(arguments: [(0.0, 0.146), (100.0, 0.103), (200.0, 0.060), (500.0, 0.060), (-5.0, 0.146)])
    func radiusFollowsPosition(position: Double, expected: Double) {
        #expect(close(TurntableMotion.grooveRadius(position: position, duration: 200), expected, 1e-9))
    }

    @Test(arguments: [(0.0, 0.146), (0.5, 0.103), (1.0, 0.060)])
    func stylusSettlesAtRadius(progress: Double, expected: Double) {
        var rig = Rig()
        rig.apply(playing(elapsed: 100_000 * progress, duration: 100_000))
        rig.run(5)
        #expect(rig.motion.armPhase == .tracking)
        #expect(rig.motion.lift == 0)
        #expect(close(rig.motion.stylusRadius, expected, 1e-4))
    }

    @Test(arguments: [nil, 0, -3, .nan, .infinity] as [TimeInterval?])
    func unusableDurationHoldsTheMiddle(duration: TimeInterval?) {
        var rig = Rig()
        rig.apply(playing(elapsed: 40, duration: duration))
        rig.run(5)
        #expect(close(rig.motion.stylusRadius, 0.103, 1e-9))
        rig.run(20)
        #expect(close(rig.motion.stylusRadius, 0.103, 1e-9))
    }

    @Test func armRestsWithoutTrack() {
        var rig = Rig()
        rig.apply(PlaybackState(timestamp: start))
        rig.run(2)
        #expect(rig.motion.armPhase == .resting)
        #expect(rig.motion.stylusRadius > Double(TurntableGeometry.platterRadius) + 0.05)
        #expect(rig.motion.platterSpeed == 0)

        rig.apply(playing(at: rig.now))
        rig.run(6)
        #expect(rig.motion.armPhase == .tracking)
        rig.apply(PlaybackState(timestamp: rig.now))
        rig.run(6)
        #expect(rig.motion.armPhase == .resting)
        #expect(close(rig.motion.armYaw, TurntableGeometry.restYaw, 1e-9))
        #expect(close(rig.motion.lift, TurntableMotion.restLift, 1e-9))
        #expect(rig.motion.platterSpeed == 0)
    }

    @Test func pausedTrackDoesNotStartTheArm() {
        var rig = Rig()
        rig.apply(playing(elapsed: 50, isPlaying: false))
        rig.run(4)
        #expect(rig.motion.armPhase == .resting)
    }

    @Test func armLiftsBeforeMovingAndLowersAfter() {
        var rig = Rig()
        rig.apply(playing())
        var phases: [TurntableMotion.ArmPhase] = []
        rig.run(5) { motion in
            if phases.last != motion.armPhase { phases.append(motion.armPhase) }
            if motion.armPhase == .swinging { #expect(motion.lift == 1) }
            if motion.armPhase == .lifting { #expect(motion.armYaw == TurntableGeometry.restYaw) }
        }
        #expect(phases == [.lifting, .swinging, .lowering, .tracking])
    }

    @Test func pauseKeepsTheArmInPlace() {
        var rig = Rig()
        rig.apply(playing(elapsed: 80))
        rig.run(6)
        rig.apply(playing(elapsed: 86, isPlaying: false, at: rig.now))
        rig.run(1)
        let radius = rig.motion.stylusRadius
        rig.run(30)
        #expect(close(rig.motion.stylusRadius, radius, 1e-6))
        #expect(rig.motion.armPhase == .tracking)
        #expect(rig.motion.lift == 0)
    }

    @Test func trackChangeIsContinuous() {
        var rig = Rig()
        rig.apply(playing(elapsed: 180))
        rig.run(6)
        var angle = rig.motion.platterAngle
        var yaw = rig.motion.armYaw
        var lift = rig.motion.lift
        rig.apply(playing("b", at: rig.now))
        #expect(rig.motion.platterAngle == angle)
        rig.run(6) { motion in
            let turned = (motion.platterAngle - angle + 360).truncatingRemainder(dividingBy: 360)
            #expect(close(turned, 200.0 / 60, 1e-6))
            #expect(motion.platterSpeed == 200)
            #expect(abs(motion.armYaw - yaw) < 0.02)
            #expect(abs(motion.lift - lift) < 0.06)
            (angle, yaw, lift) = (motion.platterAngle, motion.armYaw, motion.lift)
        }
        #expect(close(rig.motion.stylusRadius, TurntableMotion.grooveRadius(position: 6, duration: 200), 2e-4))
    }

    @Test(arguments: [true, false])
    func seekIsSmooth(isPlaying: Bool) {
        var rig = Rig()
        rig.apply(playing(elapsed: 10))
        rig.run(6)
        rig.apply(playing(elapsed: 160, isPlaying: isPlaying, at: rig.now))
        var yaw = rig.motion.armYaw
        rig.run(1.2) { motion in
            #expect(abs(motion.armYaw - yaw) < 0.02)
            yaw = motion.armYaw
        }
        // A second seek in the middle of the first one.
        rig.apply(playing(elapsed: 40, isPlaying: isPlaying, at: rig.now))
        rig.run(5) { motion in
            #expect(abs(motion.armYaw - yaw) < 0.02)
            yaw = motion.armYaw
        }
        let expected = TurntableMotion.grooveRadius(position: isPlaying ? 45 : 40, duration: 200)
        #expect(rig.motion.armPhase == .tracking)
        #expect(close(rig.motion.stylusRadius, expected, 2e-4))
    }

    @Test func smallCorrectionsKeepTheStylusDown() {
        var rig = Rig()
        rig.apply(playing(elapsed: 50))
        rig.run(6)
        rig.apply(playing(elapsed: 57, at: rig.now))
        rig.run(1) { #expect($0.lift == 0) }
        #expect(close(rig.motion.stylusRadius, TurntableMotion.grooveRadius(position: 58, duration: 200), 2e-4))
    }

    @Test func reduceMotionSnapsWithoutSpinning() {
        var motion = TurntableMotion()
        motion.apply(playing(elapsed: 100), at: start)
        motion.advance(by: 1.0 / 60, reduceMotion: true)
        #expect(motion.platterAngle == 0)
        #expect(motion.platterSpeed == 0)
        #expect(motion.armPhase == .tracking)
        #expect(motion.lift == 0)
        #expect(close(motion.stylusRadius, 0.103, 1e-4))

        motion.apply(PlaybackState(timestamp: start), at: start)
        motion.advance(by: 1.0 / 60, reduceMotion: true)
        #expect(motion.armPhase == .resting)
        #expect(motion.armYaw == TurntableGeometry.restYaw)
    }

    @Test func survivesALongSleep() {
        var motion = TurntableMotion()
        motion.apply(playing(), at: start)
        motion.advance(by: 9 * 3600)
        #expect((0..<360).contains(motion.platterAngle))
        #expect(motion.platterSpeed == 200)
        #expect(motion.armPhase == .tracking)
        #expect(close(motion.stylusRadius, 0.060, 1e-9))
    }

    @Test func oneLargeStepMatchesManySmallOnes() {
        var small = Rig()
        small.apply(playing(elapsed: 20))
        small.run(4)
        var large = TurntableMotion()
        large.apply(playing(elapsed: 20), at: start)
        large.advance(by: 4)
        #expect(close(small.motion.platterAngle, large.platterAngle, 1e-6))
        #expect(close(small.motion.armYaw, large.armYaw, 1e-3))
        #expect(small.motion.armPhase == large.armPhase)
    }

    @Test func ignoresInvalidSteps() {
        var motion = TurntableMotion()
        motion.apply(playing(), at: start)
        motion.advance(by: 2)
        let angle = motion.platterAngle
        motion.advance(by: -1)
        motion.advance(by: .nan)
        motion.advance(by: .infinity)
        #expect(motion.platterAngle == angle)
    }

    @Test func yawAndRadiusAreInverse() {
        for radius in stride(from: 0.06, through: 0.146, by: 0.01) {
            #expect(close(TurntableGeometry.stylusRadius(yaw: TurntableGeometry.yaw(stylusRadius: radius)), radius, 1e-12))
        }
    }
}
