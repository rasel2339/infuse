import AppKit

/// Turns scroll gestures into player actions: a two-finger swipe on a trackpad, a one-finger swipe
/// on a Magic Mouse, or a mouse wheel.
///
/// - Left/right seeks: right goes forward, left goes back, whatever the "natural scrolling"
///   setting. Every `pointsPerStep` of finger travel adds one step; the caller previews the target
///   while the fingers move and seeks once when they lift. A tilt wheel steps once per notch.
/// - Up/down changes the volume: fingers (or the wheel) up = louder.
///
/// A gesture's direction is decided by its first movement and kept until the fingers lift, so a
/// seek doesn't drift into the volume or back. Momentum after the lift is swallowed so neither
/// keeps sliding.
struct SwipeSeekTracker {
    enum Action: Equatable {
        /// Not a horizontal seek gesture: let the event through.
        case pass
        /// Part of a seek gesture that changes nothing yet: swallow the event.
        case consume
        /// Fingers are moving: preview this many steps from where the gesture started.
        case preview(steps: Int)
        /// Fingers lifted: seek by this many steps (0 = back to where it started).
        case commit(steps: Int)
        /// A wheel notch with no gesture phases: seek one step now (+1 forward, -1 back).
        case step(Int)
        /// Change the volume by this much (fraction of full scale, + = louder).
        case volume(Float)
    }

    struct Input {
        var phase: NSEvent.Phase
        var momentumPhase: NSEvent.Phase
        var deltaX: CGFloat
        var deltaY: CGFloat
        var hasPreciseDeltas: Bool
        var directionInverted: Bool

        init(_ event: NSEvent) {
            phase = event.phase
            momentumPhase = event.momentumPhase
            deltaX = event.scrollingDeltaX
            deltaY = event.scrollingDeltaY
            hasPreciseDeltas = event.hasPreciseScrollingDeltas
            directionInverted = event.isDirectionInvertedFromDevice
        }

        init(phase: NSEvent.Phase = [], momentumPhase: NSEvent.Phase = [], deltaX: CGFloat, deltaY: CGFloat = 0,
             hasPreciseDeltas: Bool = true, directionInverted: Bool = true) {
            self.phase = phase
            self.momentumPhase = momentumPhase
            self.deltaX = deltaX
            self.deltaY = deltaY
            self.hasPreciseDeltas = hasPreciseDeltas
            self.directionInverted = directionInverted
        }
    }

    /// Finger travel (in points) for one step.
    var pointsPerStep: CGFloat = 60
    /// Finger travel (in points) from silent to full volume.
    var pointsForFullVolume: CGFloat = 400
    /// Volume change per notch of a mouse wheel.
    var volumePerNotch: Float = 0.05
    /// Whether up/down scrolling changes the volume (otherwise it's left alone).
    var volumeEnabled = true
    /// Whether left/right scrolling seeks (otherwise it's left alone).
    var seekEnabled = true

    private enum Axis { case undecided, horizontal, vertical }
    private var axis: Axis = .undecided
    private var travel: CGFloat = 0
    private var steps = 0
    /// True between a seek gesture's lift and the end of its momentum.
    private var swallowingMomentum = false

    /// Rightward finger movement is positive. With natural scrolling the content follows the
    /// fingers, so the delta already points the way they moved; otherwise it's reversed.
    private static func fingerDelta(_ input: Input) -> CGFloat {
        input.directionInverted ? input.deltaX : -input.deltaX
    }

    /// Upward finger movement (or a wheel rolled away from you) is positive.
    private static func fingerUp(_ input: Input) -> CGFloat {
        input.directionInverted ? -input.deltaY : input.deltaY
    }

    mutating func handle(_ input: Input) -> Action {
        // Momentum after the fingers lift.
        if !input.momentumPhase.isEmpty {
            let swallow = swallowingMomentum
            if input.momentumPhase.contains(.ended) || input.momentumPhase.contains(.cancelled) {
                swallowingMomentum = false
            }
            return swallow ? .consume : .pass
        }

        // A plain wheel: tilt (or Shift-scroll) seeks one step per notch, rolling changes the volume.
        if input.phase.isEmpty {
            guard !input.hasPreciseDeltas else { return .pass }
            if abs(input.deltaX) > abs(input.deltaY), input.deltaX != 0 {
                return seekEnabled ? .step(Self.fingerDelta(input) > 0 ? 1 : -1) : .pass
            }
            guard volumeEnabled, input.deltaY != 0 else { return .pass }
            let notches = Float(abs(input.deltaY).rounded(.up))
            return .volume((Self.fingerUp(input) > 0 ? 1 : -1) * notches * volumePerNotch)
        }

        if input.phase.contains(.mayBegin) { return .pass }

        if input.phase.contains(.began) {
            axis = .undecided
            travel = 0
            steps = 0
            swallowingMomentum = false
        }

        if axis == .undecided {
            let dx = abs(input.deltaX), dy = abs(input.deltaY)
            if dx > 0 || dy > 0 { axis = dx > dy ? .horizontal : .vertical }
        }

        let ending = input.phase.contains(.ended) || input.phase.contains(.cancelled)
        if axis == .vertical {
            guard volumeEnabled else {
                if ending { axis = .undecided }
                return .pass
            }
            if ending {
                axis = .undecided
                swallowingMomentum = true
                return .consume
            }
            let up = Self.fingerUp(input)
            return up == 0 ? .consume : .volume(Float(up / pointsForFullVolume))
        }
        guard axis == .horizontal, seekEnabled else {
            if ending { axis = .undecided }
            return .pass
        }

        travel += Self.fingerDelta(input)
        let newSteps = Int((travel / pointsPerStep).rounded(.towardZero))

        if ending {
            let result = input.phase.contains(.cancelled) ? 0 : newSteps
            axis = .undecided
            travel = 0
            steps = 0
            swallowingMomentum = true
            return .commit(steps: result)
        }
        guard newSteps != steps else { return .consume }
        steps = newSteps
        return .preview(steps: newSteps)
    }
}

/// Connects a `SwipeSeekTracker` to the player: previews on the seek bar while swiping, seeks on
/// lift, and changes the volume on up/down scrolls.
@MainActor
final class SwipeSeekHandler {
    private let controller: PlaybackController
    private let ui: PlayerUIState
    private var tracker = SwipeSeekTracker()
    /// Where the current swipe started.
    private var origin: Double?

    init(controller: PlaybackController, ui: PlayerUIState) {
        self.controller = controller
        self.ui = ui
    }

    /// Returns true if the event was used (the caller should swallow it).
    func handle(_ event: NSEvent) -> Bool {
        let settings = AppSettings.shared
        tracker.seekEnabled = settings.swipeToSeek
        tracker.volumeEnabled = settings.scrollForVolume
        let stepSeconds = Double(settings.swipeSeekStep)

        switch tracker.handle(SwipeSeekTracker.Input(event)) {
        case .pass:
            return false
        case .consume:
            return true
        case .preview(let steps):
            let start = origin ?? controller.displayedTime
            origin = start
            controller.scrub(to: start + Double(steps) * stepSeconds)
            controller.showToast(Self.label(steps: steps, stepSeconds: stepSeconds, target: controller.displayedTime))
        case .commit(let steps):
            if let start = origin {
                controller.endScrub(at: start + Double(steps) * stepSeconds)
            }
            origin = nil
        case .step(let direction):
            controller.skip(by: Double(direction) * stepSeconds)
            controller.showToast(Self.label(steps: direction, stepSeconds: stepSeconds, target: controller.displayedTime))
        case .volume(let change):
            let before = controller.isMuted ? 0 : controller.volume
            controller.setVolume(before + change)
            controller.showToast(Self.volumeLabel(controller.volume))
        }
        // Seeking and volume keep the controls hidden; the toast is the feedback.
        return true
    }

    static func volumeLabel(_ volume: Float) -> String {
        volume <= 0 ? "Volume: muted" : "Volume \(Int((volume * 100).rounded()))%"
    }

    static func label(steps: Int, stepSeconds: Double, target: Double) -> String {
        let seconds = Int(abs(Double(steps) * stepSeconds))
        let amount = seconds >= 60 && seconds % 60 == 0 ? "\(seconds / 60) min" : "\(seconds) s"
        let arrow = steps >= 0 ? "»" : "«"
        let sign = steps >= 0 ? "+" : "−"
        return "\(arrow) \(sign)\(amount) · \(Formatting.time(target))"
    }
}
