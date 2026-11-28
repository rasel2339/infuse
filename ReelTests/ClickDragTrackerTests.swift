import XCTest
import AppKit
@testable import Reel

final class ClickDragTrackerTests: XCTestCase {
    func testClickWithoutMovingIsAClick() {
        var t = ClickDragTracker()
        t.down(at: CGPoint(x: 100, y: 100))
        XCTAssertEqual(t.dragged(to: CGPoint(x: 101, y: 102)), .none)   // a small wobble
        XCTAssertEqual(t.up(clickCount: 1), .click(count: 1))
        XCTAssertFalse(t.isPressed)
    }

    func testDoubleClick() {
        var t = ClickDragTracker()
        t.down(at: .zero)
        XCTAssertEqual(t.up(clickCount: 2), .click(count: 2))
    }

    func testMovingStartsAWindowDragOnceAndNoClickFollows() {
        var t = ClickDragTracker(dragThreshold: 4)
        t.down(at: CGPoint(x: 10, y: 10))
        XCTAssertEqual(t.dragged(to: CGPoint(x: 13, y: 13)), .startWindowDrag)   // 4.2 pt
        XCTAssertEqual(t.dragged(to: CGPoint(x: 40, y: 40)), .none)
        XCTAssertEqual(t.up(clickCount: 1), .none)
    }

    func testEventsWithoutAPressAreIgnored() {
        var t = ClickDragTracker()
        XCTAssertEqual(t.dragged(to: CGPoint(x: 50, y: 50)), .none)
        XCTAssertEqual(t.up(clickCount: 1), .none)
        t.down(at: .zero)
        t.cancel()
        XCTAssertEqual(t.up(clickCount: 1), .none)
    }
}

@MainActor
final class VideoMouseHandlerTests: XCTestCase {
    private func event(_ type: NSEvent.EventType, _ window: NSWindow, at p: CGPoint, clicks: Int = 1) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                           windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
    }

    func testPressesOnThePictureAreTakenButNotOnControls() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 360),
                              styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.contentView = NSView()
        let ui = PlayerUIState()
        let controller = PlaybackController(url: URL(fileURLWithPath: "/tmp/none.mkv"))
        let handler = VideoMouseHandler(window: window, controller: controller, ui: ui)
        let middle = CGPoint(x: 320, y: 180)

        // On the picture: press and release are both used (a click).
        XCTAssertTrue(handler.handle(event(.leftMouseDown, window, at: middle)))
        XCTAssertTrue(handler.handle(event(.leftMouseUp, window, at: middle)))

        // Over the control bar: left for the controls.
        ui.isInteracting = true
        XCTAssertFalse(handler.handle(event(.leftMouseDown, window, at: middle)))
        XCTAssertFalse(handler.handle(event(.leftMouseUp, window, at: middle)))
        ui.isInteracting = false

        // A stale "over banner" flag with no banner showing doesn't block the picture.
        ui.isOverBanner = true
        XCTAssertTrue(handler.handle(event(.leftMouseDown, window, at: middle)))
        XCTAssertTrue(handler.handle(event(.leftMouseUp, window, at: middle, clicks: 2)))

        // Events for other windows are ignored.
        let other = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
        XCTAssertFalse(handler.handle(event(.leftMouseDown, other, at: CGPoint(x: 50, y: 50))))
    }
}
