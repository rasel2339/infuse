import AppKit
import AVFoundation

/// The player window: black, title bar hidden in the content, sized to the video's aspect ratio.
/// One player at a time; opening another file replaces the current one.
@MainActor
final class PlayerWindowController: NSWindowController, NSWindowDelegate {
    private(set) static var current: PlayerWindowController?

    let controller: PlaybackController
    let ui = PlayerUIState()
    private var keyMonitor: Any?
    private var scrollMonitor: Any?
    private var mouseMonitor: Any?
    private lazy var videoMouse = window.map { VideoMouseHandler(window: $0, controller: controller, ui: ui) }
    private lazy var swipeSeek = SwipeSeekHandler(controller: controller, ui: ui)
    private var nowPlaying: NowPlaying?
    private var pictureInPicture: PictureInPicture?
    private var nowPlayingTimer: Timer?

    static func open(_ url: URL, startAt: Double = 0, history: PlaybackHistory? = nil,
                     preferences: PlaybackController.Preferences = .init()) {
        var wasFullScreen = false
        var oldFrame: NSRect?
        if let existing = current {
            wasFullScreen = existing.window?.styleMask.contains(.fullScreen) == true
            oldFrame = existing.window?.frame
            existing.window?.close()   // windowWillClose tears the old one down
        }
        let wc = PlayerWindowController(url: url, history: history, preferences: preferences)
        current = wc
        if let oldFrame, !wasFullScreen { wc.window?.setFrame(oldFrame, display: false) }
        wc.showWindow(nil)
        wc.window?.makeKeyAndOrderFront(nil)
        // Going from one episode to the next stays in full screen.
        if wasFullScreen { wc.window?.toggleFullScreen(nil) }
        wc.controller.open(startAt: startAt, autoplay: true)
    }

    init(url: URL, history: PlaybackHistory?, preferences: PlaybackController.Preferences) {
        controller = PlaybackController(url: url, history: history, preferences: preferences)
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = NSSize(width: min(1280, screen.width * 0.7), height: min(720, screen.height * 0.7))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        let name = MovieTitle(fileName: url.lastPathComponent)
        window.title = [name.title, name.subtitle].compactMap { $0 }.joined(separator: " — ")
        window.representedURL = url
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.backgroundColor = .black
        window.isMovableByWindowBackground = true
        window.acceptsMouseMovedEvents = true
        window.collectionBehavior = [.fullScreenPrimary, .managed]
        window.minSize = NSSize(width: 480, height: 270)
        window.center()
        window.setFrameAutosaveName("ReelPlayerWindow")
        super.init(window: window)

        window.delegate = self
        window.contentView = PlayerView(controller: controller, ui: ui)
        ui.toggleFullScreen = { [weak window] in window?.toggleFullScreen(nil) }
        controller.onOpened = { [weak self] media in self?.fit(to: media.displaySize) }
        installKeyMonitor()

        let nowPlaying = NowPlaying(controller: controller)
        self.nowPlaying = nowPlaying
        let pip = PictureInPicture(controller: controller)
        pictureInPicture = pip
        ui.pictureInPictureSupported = PictureInPicture.isSupported
        ui.togglePictureInPicture = { [weak pip] in pip?.toggle() }
        controller.onTransportChange = { [weak nowPlaying, weak pip] in
            nowPlaying?.update()
            pip?.invalidate()
        }
        // Keep the Now Playing position fresh (the system extrapolates in between).
        nowPlayingTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak nowPlaying] _ in
            MainActor.assumeIsolated { nowPlaying?.update() }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Resizes the window to the video's display aspect ratio, within 80% of the screen.
    private func fit(to displaySize: CGSize?) {
        guard let window, let size = displaySize, size.width > 0, size.height > 0,
              !window.styleMask.contains(.fullScreen) else { return }
        let visible = (window.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        let maxW = visible.width * 0.8, maxH = visible.height * 0.8
        let scale = min(1, min(maxW / size.width, maxH / size.height))
        let content = NSSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        window.contentAspectRatio = size
        var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: content))
        frame.origin = NSPoint(x: visible.midX - frame.width / 2, y: visible.midY - frame.height / 2)
        window.setFrame(frame, display: true, animate: false)
    }

    // MARK: - Keyboard, swipes and mouse

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            return KeyCommands.handle(event, controller: self.controller, ui: self.ui, window: self.window) ? nil : event
        }
        // Horizontal swipes (trackpad, Magic Mouse) seek back and forward.
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            return self.swipeSeek.handle(event) ? nil : event
        }
        // Drag the picture to move the window; click to play/pause, double-click for full screen.
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            return self.videoMouse?.handle(event) == true ? nil : event
        }
    }

    // MARK: - NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
        scrollMonitor = nil
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        mouseMonitor = nil
        (window?.contentView as? PlayerView)?.tearDown()
        nowPlayingTimer?.invalidate()
        nowPlaying?.tearDown()
        controller.close()
        AppModel.shared.historyChanged()
        if Self.current === self { Self.current = nil }
    }

    func windowDidEnterFullScreen(_ notification: Notification) { ui.onActivity?() }
    func windowDidExitFullScreen(_ notification: Notification) { ui.onActivity?() }
}
