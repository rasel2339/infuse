import XCTest
import AppKit
@testable import Reel

final class SwipeSeekTests: XCTestCase {
    typealias Input = SwipeSeekTracker.Input

    /// Feeds one swipe: began, `moves` changed events of `dx` each, then ended.
    private func swipe(_ t: inout SwipeSeekTracker, dx: CGFloat, dy: CGFloat = 0, moves: Int,
                       inverted: Bool = true) -> [SwipeSeekTracker.Action] {
        var out = [t.handle(Input(phase: .began, deltaX: dx, deltaY: dy, directionInverted: inverted))]
        for _ in 0..<moves { out.append(t.handle(Input(phase: .changed, deltaX: dx, deltaY: dy, directionInverted: inverted))) }
        out.append(t.handle(Input(phase: .ended, deltaX: 0, directionInverted: inverted)))
        return out
    }

    func testSwipeRightGoesForwardInSteps() {
        var t = SwipeSeekTracker(pointsPerStep: 60)
        let actions = swipe(&t, dx: 20, moves: 8)   // 9 × 20 = 180 pt → 3 steps
        XCTAssertEqual(actions.compactMap { if case .preview(let s) = $0 { s } else { nil } }, [1, 2, 3])
        XCTAssertEqual(actions.last, .commit(steps: 3))
    }

    func testSwipeLeftGoesBack() {
        var t = SwipeSeekTracker(pointsPerStep: 60)
        XCTAssertEqual(swipe(&t, dx: -30, moves: 3).last, .commit(steps: -2))
    }

    func testDirectionFollowsFingersWithoutNaturalScrolling() {
        // Traditional scrolling reports the opposite sign for the same finger movement.
        var t = SwipeSeekTracker(pointsPerStep: 60)
        XCTAssertEqual(swipe(&t, dx: -30, moves: 3, inverted: false).last, .commit(steps: 2))
    }

    func testShortSwipeDoesNothing() {
        var t = SwipeSeekTracker(pointsPerStep: 60)
        let actions = swipe(&t, dx: 10, moves: 2)
        XCTAssertEqual(actions.dropLast(), [.consume, .consume, .consume])
        XCTAssertEqual(actions.last, .commit(steps: 0))
    }

    func testVerticalScrollIsLeftAloneWhenVolumeIsOff() {
        var t = SwipeSeekTracker(pointsPerStep: 60)
        t.volumeEnabled = false
        let actions = swipe(&t, dx: 5, dy: 40, moves: 5)
        XCTAssertTrue(actions.allSatisfy { $0 == .pass })
    }

    // MARK: Volume

    private func volumeTotal(_ actions: [SwipeSeekTracker.Action]) -> Float {
        actions.reduce(0) { if case .volume(let v) = $1 { $0 + v } else { $0 } }
    }

    func testFingersUpRaiseVolume() {
        // Natural scrolling: fingers up report negative deltaY.
        var t = SwipeSeekTracker()
        t.pointsForFullVolume = 400
        let actions = swipe(&t, dx: 0, dy: -20, moves: 9)   // 10 × 20 = 200 pt up
        XCTAssertEqual(volumeTotal(actions), 0.5, accuracy: 0.0001)
        XCTAssertFalse(actions.contains(.pass))
    }

    func testFingersDownLowerVolumeWithoutNaturalScrolling() {
        var t = SwipeSeekTracker()
        t.pointsForFullVolume = 400
        let actions = swipe(&t, dx: 0, dy: -20, moves: 3, inverted: false)   // 80 pt down
        XCTAssertEqual(volumeTotal(actions), -0.2, accuracy: 0.0001)
    }

    func testGestureKeepsItsFirstDirection() {
        // Starts horizontal, then wanders vertically: still a seek, never a volume change.
        var t = SwipeSeekTracker(pointsPerStep: 60)
        var actions = [t.handle(Input(phase: .began, deltaX: 30, deltaY: 0))]
        actions.append(t.handle(Input(phase: .changed, deltaX: 40, deltaY: 0)))
        actions.append(t.handle(Input(phase: .changed, deltaX: 0, deltaY: -50)))
        actions.append(t.handle(Input(phase: .ended, deltaX: 0)))
        XCTAssertEqual(volumeTotal(actions), 0)
        XCTAssertEqual(actions.last, .commit(steps: 1))
    }

    func testMomentumAfterVolumeScrollIsSwallowed() {
        var t = SwipeSeekTracker()
        _ = swipe(&t, dx: 0, dy: -20, moves: 3)
        XCTAssertEqual(t.handle(Input(momentumPhase: .changed, deltaX: 0, deltaY: -30)), .consume)
    }

    func testMouseWheelChangesVolumePerNotch() {
        var t = SwipeSeekTracker()
        t.volumePerNotch = 0.05
        // A classic wheel isn't inverted: rolling away from you reports positive deltaY.
        XCTAssertEqual(t.handle(Input(deltaX: 0, deltaY: 1, hasPreciseDeltas: false, directionInverted: false)), .volume(0.05))
        XCTAssertEqual(t.handle(Input(deltaX: 0, deltaY: -2, hasPreciseDeltas: false, directionInverted: false)), .volume(-0.1))
        t.volumeEnabled = false
        XCTAssertEqual(t.handle(Input(deltaX: 0, deltaY: 1, hasPreciseDeltas: false, directionInverted: false)), .pass)
    }

    func testSeekOffLeavesHorizontalAlone() {
        var t = SwipeSeekTracker(pointsPerStep: 60)
        t.seekEnabled = false
        XCTAssertTrue(swipe(&t, dx: 40, moves: 4).allSatisfy { $0 == .pass })
    }

    func testMomentumAfterSwipeIsSwallowedButNotOtherwise() {
        var t = SwipeSeekTracker(pointsPerStep: 60)
        _ = swipe(&t, dx: 40, moves: 3)
        XCTAssertEqual(t.handle(Input(momentumPhase: .began, deltaX: 30)), .consume)
        XCTAssertEqual(t.handle(Input(momentumPhase: .changed, deltaX: 30)), .consume)
        XCTAssertEqual(t.handle(Input(momentumPhase: .ended, deltaX: 0)), .consume)
        // Momentum from some other gesture passes through.
        XCTAssertEqual(t.handle(Input(momentumPhase: .changed, deltaX: 30)), .pass)
    }

    func testCancelledSwipeReturnsToStart() {
        var t = SwipeSeekTracker(pointsPerStep: 60)
        _ = t.handle(Input(phase: .began, deltaX: 100))
        XCTAssertEqual(t.handle(Input(phase: .cancelled, deltaX: 0)), .commit(steps: 0))
    }

    func testTiltWheelStepsOncePerNotch() {
        var t = SwipeSeekTracker()
        XCTAssertEqual(t.handle(Input(deltaX: 1, hasPreciseDeltas: false, directionInverted: true)), .step(1))
        XCTAssertEqual(t.handle(Input(deltaX: -1, hasPreciseDeltas: false, directionInverted: true)), .step(-1))
    }

    @MainActor
    func testLabel() {
        XCTAssertEqual(SwipeSeekHandler.label(steps: 3, stepSeconds: 10, target: 754), "» +30 s · 12:34")
        XCTAssertEqual(SwipeSeekHandler.label(steps: -2, stepSeconds: 30, target: 60), "« −1 min · 1:00")
        XCTAssertEqual(SwipeSeekHandler.volumeLabel(0.454), "Volume 45%")
        XCTAssertEqual(SwipeSeekHandler.volumeLabel(0), "Volume: muted")
    }
}
