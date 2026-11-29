import AppKit

/// Receives files opened from Finder ("Open With", double-click, drag onto the Dock icon).
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var finishedLaunching = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        FFmpegLogging.install()
        _ = VideoFormatFactory.registerSupplementalDecoders
        MainActor.assumeIsolated { AudioOutputMonitor.shared.start() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        finishedLaunching = true
        Task { @MainActor in LibraryStore.shared.rescan() }
    }

    /// Clicking the Dock icon with no windows open shows the library again.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { LibraryLaunch.libraryWindow?.makeKeyAndOrderFront(nil) }
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        // Started by opening a video: show just the player, not the library window too.
        if !finishedLaunching {
            MainActor.assumeIsolated {
                LibraryLaunch.hideOnLaunch = true
                LibraryLaunch.libraryWindow?.orderOut(nil)   // in case it already exists
            }
        }
        Task { @MainActor in
            AppModel.shared.open(urls)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

/// Keeps the library window out of the way when the app was started by opening a video.
@MainActor
enum LibraryLaunch {
    static var hideOnLaunch = false

    /// SwiftUI names the window after the scene id ("library", "library-AppWindow-1" …).
    static var libraryWindow: NSWindow? {
        NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("library") == true }
    }
}
