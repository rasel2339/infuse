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

    func testVerticalScrollIsLeftAlone() {
        var t = SwipeSeekTracker(pointsPerStep: 60)
        let actions = swipe(&t, dx: 5, dy: 40, moves: 5)
        XCTAssertTrue(actions.allSatisfy { $0 == .pass })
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
        XCTAssertEqual(t.handle(Input(deltaX: 0, deltaY: 3, hasPreciseDeltas: false)), .pass)
    }

    @MainActor
    func testLabel() {
        XCTAssertEqual(SwipeSeekHandler.label(steps: 3, stepSeconds: 10, target: 754), "» +30 s · 12:34")
        XCTAssertEqual(SwipeSeekHandler.label(steps: -2, stepSeconds: 30, target: 60), "« −1 min · 1:00")
    }
}
