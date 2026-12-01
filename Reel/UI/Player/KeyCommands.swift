import AppKit

/// Player keyboard shortcuts.
///   Space play/pause · ←/→ ±10 s · ⇧←/→ ±60 s · ↑/↓ volume · F full screen · M mute · Esc exit full screen
///   I info overlay · S cycle subtitles · A cycle audio tracks · Z zoom to fill
///   G / H subtitles earlier / later · [ / ] intro start / end · N next episode · P screenshot
///   , / . previous / next chapter · B sound boost
@MainActor
enum KeyCommands {
    static func handle(_ event: NSEvent, controller: PlaybackController, ui: PlayerUIState, window: NSWindow?) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        // Leave ⌘-shortcuts (⌘W, ⌘Q, ⌘O …) to the menu.
        if flags.contains(.command) || flags.contains(.control) || flags.contains(.option) { return false }
        let shift = flags.contains(.shift)

        switch event.keyCode {
        case 49:  // space
            controller.togglePlayPause()
        // Seeking and volume keep the controls hidden; a toast shows what changed instead.
        case 123, 124: // ← / →
            let seconds: Double = (shift ? 60 : 10) * (event.keyCode == 123 ? -1 : 1)
            controller.skip(by: seconds)
            controller.showToast(SwipeSeekHandler.label(steps: seconds < 0 ? -1 : 1, stepSeconds: abs(seconds),
                                                        target: controller.displayedTime))
            return true
        case 125, 126: // ↓ / ↑
            let before = controller.isMuted ? 0 : controller.volume
            controller.setVolume(before + (event.keyCode == 126 ? 0.1 : -0.1))
            controller.showToast(SwipeSeekHandler.volumeLabel(controller.volume))
            return true
        case 53:  // esc
            guard let window, window.styleMask.contains(.fullScreen) else { return false }
            window.toggleFullScreen(nil)
        default:
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "f": window?.toggleFullScreen(nil)
            case "m": controller.setMuted(!controller.isMuted)
            case "i": ui.showInfo.toggle()
            case "s": controller.cycleSubtitles()
            case "a": controller.cycleAudio()
            case "z": controller.toggleZoomToFill()
            case "g": controller.shiftSubtitles(by: shift ? -1 : -0.1)
            case "h": controller.shiftSubtitles(by: shift ? 1 : 0.1)
            case "[": controller.markIntroStart()
            case "]": controller.markIntroEnd()
            case "n": controller.playNextEpisode()
            case "p": controller.takeScreenshot()
            case "b":
                let all = SoundEnhancement.allCases
                controller.setSoundEnhancement(all[((all.firstIndex(of: controller.soundEnhancement) ?? 0) + 1) % all.count])
            case ".": controller.nextChapter()
            case ",": controller.previousChapter()
            default: return false
            }
        }
        ui.onActivity?()
        return true
    }
}
