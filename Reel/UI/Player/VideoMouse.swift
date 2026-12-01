import AppKit

/// Tells a press on the video apart: drag it to move the window, double-click for full screen,
/// and (if turned on in Settings) click to play/pause.
struct ClickDragTracker {
    enum Action: Equatable {
        case none
        /// The mouse moved far enough while pressed: hand the press to the window to move it.
        case startWindowDrag
        /// Released without moving: a click (1) or double-click (2+).
        case click(count: Int)
    }

    /// How far (in points) the mouse may wander before a press becomes a drag.
    var dragThreshold: CGFloat = 4
    private var downAt: CGPoint?

    var isPressed: Bool { downAt != nil }

    mutating func down(at point: CGPoint) {
        downAt = point
    }

    mutating func dragged(to point: CGPoint) -> Action {
        guard let start = downAt else { return .none }
        guard hypot(point.x - start.x, point.y - start.y) >= dragThreshold else { return .none }
        downAt = nil
        return .startWindowDrag
    }

    mutating func up(clickCount: Int) -> Action {
        guard downAt != nil else { return .none }
        downAt = nil
        return .click(count: max(1, clickCount))
    }

    mutating func cancel() { downAt = nil }
}

/// Mouse handling for the video area of the player window.
@MainActor
final class VideoMouseHandler {
    private weak var window: NSWindow?
    private let controller: PlaybackController
    private let ui: PlayerUIState
    private var tracker = ClickDragTracker()
    private var pressEvent: NSEvent?
    private var singleClick: DispatchWorkItem?

    init(window: NSWindow, controller: PlaybackController, ui: PlayerUIState) {
        self.window = window
        self.controller = controller
        self.ui = ui
    }

    /// Returns true if the event was used (the caller should swallow it).
    func handle(_ event: NSEvent) -> Bool {
        guard let window, event.window === window else { return false }
        switch event.type {
        case .leftMouseDown:
            guard isOverVideo(event, in: window) else { tracker.cancel(); return false }
            tracker.down(at: event.locationInWindow)
            pressEvent = event
            return true
        case .leftMouseDragged:
            guard tracker.isPressed else { return false }
            if tracker.dragged(to: event.locationInWindow) == .startWindowDrag, let press = pressEvent {
                pressEvent = nil
                singleClick?.cancel()
                // Moves the window with the mouse until the button is released.
                window.performDrag(with: press)
            }
            return true
        case .leftMouseUp:
            guard tracker.isPressed else { return false }
            pressEvent = nil
            if case .click(let count) = tracker.up(clickCount: event.clickCount) { click(count) }
            return true
        default:
            return false
        }
    }

    private func click(_ count: Int) {
        singleClick?.cancel()
        if count >= 2 {
            ui.toggleFullScreen?()
            return
        }
        // A single click does nothing unless "Click to play or pause" is on in Settings › Controls.
        guard AppSettings.shared.clickToPlayPause else {
            ui.onActivity?()
            return
        }
        // Wait out the double-click time so a double-click doesn't also pause.
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.controller.togglePlayPause()
            self.ui.onActivity?()
        }
        singleClick = work
        DispatchQueue.main.asyncAfter(deadline: .now() + NSEvent.doubleClickInterval, execute: work)
    }

    /// True when the press is on the picture itself: not on the control bar or a banner, and
    /// not on the window's own buttons in the title bar.
    private func isOverVideo(_ event: NSEvent, in window: NSWindow) -> Bool {
        if ui.isInteracting { return false }
        // A banner that was just closed can't report the pointer leaving it, so only trust the
        // flag while one is showing.
        let bannerShowing = controller.resumedFrom != nil || controller.virtualSurroundOffer != nil
            || controller.showSkipIntro || controller.showUpNext
        if bannerShowing && ui.isOverBanner { return false }
        guard let content = window.contentView else { return false }
        if let frame = content.superview, let hit = frame.hitTest(frame.convert(event.locationInWindow, from: nil)) {
            if hit is NSControl || !hit.isDescendant(of: content) { return false }
        }
        return content.bounds.contains(content.convert(event.locationInWindow, from: nil))
    }
}
