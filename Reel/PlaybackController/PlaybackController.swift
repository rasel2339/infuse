import AppKit
import AVFoundation
import Observation

/// UI-facing playback state and commands for one open file (main actor).
@MainActor
@Observable
final class PlaybackController {
    enum Status: Equatable {
        case opening
        case ready
        case playing
        case paused
        case ended
        case failed(String)
    }

    let url: URL
    /// A readable name from the file name ("A Talent For Murder (2026)").
    let movieTitle: MovieTitle
    let videoLayer: AVSampleBufferDisplayLayer
    private(set) var status: Status = .opening
    private(set) var media: PlaybackEngine.OpenedMedia?
    private(set) var currentTime: Double = 0
    private(set) var duration: Double = 0
    private(set) var isBuffering = true
    private(set) var warning: String?
    private(set) var speed: Float = 1
    private(set) var volume: Float = 1
    private(set) var isMuted = false
    /// While the user drags the seek bar, the position they are pointing at.
    private(set) var scrubPosition: Double?
    /// What decodes/renders the picture and sound, e.g. "Dolby Vision Profile 8.1 · hardware decode".
    private(set) var videoRenderPath: String?
    private(set) var audioRenderPath: String?
    /// Subtitle tracks (embedded + external files next to the video) and the one shown.
    private(set) var subtitleTracks: [SubtitleTrack] = []
    private(set) var selectedSubtitleID: String?
    /// Short message shown briefly over the video ("Subtitles: English · SRT").
    private(set) var toast: String?
    @ObservationIgnored private(set) var subtitles: SubtitleManager?
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    /// Audio tracks of the file and the one playing.
    private(set) var audioTracks: [StreamInfo] = []
    private(set) var selectedAudioIndex: Int?
    /// Set when playback resumed from a saved position (shows the "Start Over" banner).
    private(set) var resumedFrom: Double?
    /// How the sound is rendered right now, and where it goes.
    private(set) var audioRendering: AudioRendering = .spatial
    private(set) var outputDevice: AudioOutputDevice?
    /// Non-nil while offering "Use Virtual Surround for <device>?".
    private(set) var virtualSurroundOffer: AudioOutputDevice?
    @ObservationIgnored private var routeTracker = AudioRouteTracker()
    @ObservationIgnored private var routeObservers: [NSObjectProtocol] = []

    /// What was chosen for this file last time.
    struct Preferences {
        var audioStreamIndex: Int?
        var subtitleTrackID: String?
        var subtitlesOff = false
    }

    let identity: FileIdentity
    @ObservationIgnored private let history: PlaybackHistory?
    @ObservationIgnored private let preferences: Preferences
    @ObservationIgnored private var lastRecorded: Double = -100
    /// Called whenever transport state changes (play/pause/seek/rate/end) — for Now Playing and PiP.
    @ObservationIgnored var onTransportChange: (() -> Void)?

    /// Called once the file is open (e.g. so the window can size itself to the video).
    var onOpened: ((PlaybackEngine.OpenedMedia) -> Void)?

    @ObservationIgnored private let engine: PlaybackEngine
    @ObservationIgnored private let sleepAssertion = DisplaySleepAssertion()
    @ObservationIgnored private var lastScrubSeek = Date.distantPast
    @ObservationIgnored private var wantsPlay = true
    @ObservationIgnored private var volumeObservers: [NSObjectProtocol] = []

    var isPlaying: Bool { status == .playing }

    /// The playback clock read directly from the synchronizer (for frame-accurate subtitles).
    var preciseTime: Double { scrubPosition ?? engine.currentTime }
    var displayedTime: Double { scrubPosition ?? currentTime }

    init(url: URL, history: PlaybackHistory? = nil, preferences: Preferences = Preferences()) {
        self.url = url
        movieTitle = MovieTitle(fileName: url.lastPathComponent)
        identity = FileIdentity(url: url)
        self.history = history
        self.preferences = preferences
        let layer = AVSampleBufferDisplayLayer()
        layer.videoGravity = .resizeAspect
        layer.backgroundColor = CGColor(gray: 0, alpha: 1)
        videoLayer = layer
        engine = PlaybackEngine(url: url, videoLayer: layer)
        engine.onEvent = { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
        }
        observeVolumeUnmounts()
        observeAudioRouting()
    }

    func open(startAt: Double = 0, autoplay: Bool = true) {
        subtitleDelay = SubtitleDelays.value(for: identity)
        wantsPlay = autoplay
        if startAt > 0 { resumedFrom = startAt }
        updateAudioRoute()      // queued before open, so the first audio path is already right
        engine.setEnhancement(AppSettings.shared.soundEnhancement)
        engine.open(startAt: startAt, autoplay: autoplay, preferredAudioStream: preferences.audioStreamIndex,
                    languages: AppSettings.shared.languagePreferences,
                    keepSubtitleChoice: preferences.subtitlesOff || preferences.subtitleTrackID != nil)
    }

    /// "Start Over" after an automatic resume.
    func startOver() {
        resumedFrom = nil
        seek(to: 0)
    }

    func dismissResumeBanner() { resumedFrom = nil }

    // MARK: - Transport

    func play() {
        guard canControl else { return }
        wantsPlay = true
        engine.play()
        status = .playing
        updateSleepAssertion()
        onTransportChange?()
    }

    func pause() {
        guard canControl else { return }
        wantsPlay = false
        engine.pause()
        status = .paused
        updateSleepAssertion()
        recordProgress()
        onTransportChange?()
    }

    func togglePlayPause() {
        isPlaying ? pause() : play()
    }

    func seek(to seconds: Double) {
        guard canControl else { return }
        let t = clamp(seconds)
        currentTime = t
        if status == .ended { status = .paused }
        engine.seek(to: t, mode: .accurate)
        onTransportChange?()
    }

    func skip(by delta: Double) {
        seek(to: (scrubPosition ?? engine.currentTime) + delta)
    }

    /// Seek-bar dragging: cheap keyframe seeks while moving (throttled), one accurate seek on release.
    func scrub(to seconds: Double) {
        guard canControl else { return }
        let t = clamp(seconds)
        scrubPosition = t
        if Date().timeIntervalSince(lastScrubSeek) > 0.12 {
            lastScrubSeek = Date()
            engine.seek(to: t, mode: .keyframe)
        }
    }

    func endScrub(at seconds: Double) {
        let t = clamp(seconds)
        scrubPosition = nil
        seek(to: t)
    }

    // MARK: Frames, chapters, sleep timer

    @ObservationIgnored private var grabber: FrameGrabber?
    @ObservationIgnored private var previews: [Int: CGImage] = [:]
    var chapters: [Chapter] { media?.info.chapters ?? [] }

    /// Seconds per seek-bar preview picture (nearby positions share one).
    static let previewStep = 10.0

    /// A small picture of the moment at `seconds` (cached; decoded in the background).
    func preview(at seconds: Double) async -> CGImage? {
        let bucket = Int(seconds / Self.previewStep)
        if let cached = previews[bucket] { return cached }
        guard let grabber else { return nil }
        let image = await grabber.thumbnail(at: Double(bucket) * Self.previewStep + 1, width: 224)
        if let image { previews[bucket] = image }
        if previews.count > 400 { previews.removeAll() }
        return image
    }

    func cachedPreview(at seconds: Double) -> CGImage? { previews[Int(seconds / Self.previewStep)] }

    /// Saves the current frame to the Desktop (HDR kept as HEIC).
    func takeScreenshot() {
        guard let grabber else { return }
        let t = preciseTime
        let name = MediaItem.displayTitle(movieTitle)
        showToast("Taking screenshot…")
        Task {
            do {
                let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
                let file = try await grabber.screenshot(at: t, name: name, folder: desktop)
                showToast("Screenshot saved to Desktop: \(file.lastPathComponent)")
            } catch {
                showToast("Screenshot failed: \(error.localizedDescription)")
            }
        }
    }

    var currentChapter: Chapter? { chapters.last { $0.start <= currentTime + 0.5 } }

    func nextChapter() {
        guard let next = chapters.first(where: { $0.start > currentTime + 1 }) else { showToast("Last chapter"); return }
        seek(to: next.start)
        showToast(next.title ?? "Chapter \((chapters.firstIndex(of: next) ?? 0) + 1)")
    }

    func previousChapter() {
        // Back to the start of this chapter, or the one before if we're near its start.
        let starts = chapters.filter { $0.start < currentTime - 3 }
        guard let prev = starts.last else { seek(to: 0); return }
        seek(to: prev.start)
        showToast(prev.title ?? "Chapter \((chapters.firstIndex(of: prev) ?? 0) + 1)")
    }

    func goToChapter(_ c: Chapter) { seek(to: c.start) }

    enum SleepTimer: Equatable {
        case minutes(Int), endOfVideo
    }
    /// When the sleep timer pauses playback (nil = off).
    private(set) var sleepTimer: SleepTimer?
    private(set) var sleepAt: Date?
    @ObservationIgnored private var sleepTask: Task<Void, Never>?

    func setSleepTimer(_ timer: SleepTimer?) {
        sleepTask?.cancel()
        sleepTimer = timer
        sleepAt = nil
        switch timer {
        case nil:
            showToast("Sleep timer off")
        case .endOfVideo:
            showToast("Will stop at the end of this video")
        case .minutes(let m):
            let at = Date().addingTimeInterval(Double(m) * 60)
            sleepAt = at
            showToast("Will pause in \(m) minutes")
            sleepTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(Double(m) * 60))
                guard !Task.isCancelled, let self else { return }
                if self.isPlaying { self.togglePlayPause() }
                self.sleepTimer = nil
                self.sleepAt = nil
                self.showToast("Sleep timer: paused")
            }
        }
    }

    // MARK: Next episode and intro

    /// The episode after this one, if it's on disk.
    private(set) var nextEpisode: URL?
    /// Seconds left before the next episode starts (counts down after the end).
    private(set) var upNextCountdown: Int?
    private(set) var upNextDismissed = false
    @ObservationIgnored private var countdownTask: Task<Void, Never>?
    /// Where this series' intro is (marked once with [ and ]).
    private(set) var intro: ClosedRange<Double>?

    var isEpisode: Bool { movieTitle.episode != nil }

    /// Show "Up Next" in the last 25 seconds (the credits) and after the end.
    var showUpNext: Bool {
        guard nextEpisode != nil, !upNextDismissed, duration > 60 else { return false }
        return status == .ended || duration - currentTime <= 25
    }

    var showSkipIntro: Bool {
        guard let intro, status == .playing || status == .paused else { return false }
        return currentTime >= intro.lowerBound && currentTime < intro.upperBound - 1
    }

    func skipIntro() {
        guard let intro else { return }
        seek(to: intro.upperBound)
        showToast("Skipped intro")
    }

    func markIntroStart() {
        guard isEpisode else { showToast("Intro marks are for TV episodes"); return }
        Episodes.setIntro(series: movieTitle.name, start: currentTime, end: nil)
        intro = Episodes.intro(series: movieTitle.name)
        showToast("Intro starts at \(Formatting.time(currentTime)) — press ] where it ends")
    }

    func markIntroEnd() {
        guard isEpisode else { showToast("Intro marks are for TV episodes"); return }
        Episodes.setIntro(series: movieTitle.name, start: nil, end: currentTime)
        intro = Episodes.intro(series: movieTitle.name)
        showToast(intro == nil ? "Mark where the intro starts first ([)"
                               : "Intro marked for every \(movieTitle.name) episode — Skip Intro will appear")
    }

    var soundEnhancement: SoundEnhancement { AppSettings.shared.soundEnhancement }

    func setSoundEnhancement(_ value: SoundEnhancement) {
        AppSettings.shared.soundEnhancement = value
        engine.setEnhancement(value)
        showToast(value == .off ? "Sound boost off" : "Sound: \(value.label)")
    }

    func clearIntro() {
        Episodes.clearIntro(series: movieTitle.name)
        intro = nil
        showToast("Intro marks removed")
    }

    func playNextEpisode() {
        guard let next = nextEpisode else { return }
        countdownTask?.cancel()
        AppModel.shared.play(next)
    }

    func dismissUpNext() {
        countdownTask?.cancel()
        upNextCountdown = nil
        upNextDismissed = true
    }

    private func startUpNextCountdown() {
        if sleepTimer == .endOfVideo {
            sleepTimer = nil
            upNextDismissed = true
            showToast("Sleep timer: stopped at the end")
            return
        }
        guard nextEpisode != nil, !upNextDismissed, AppSettings.shared.autoplayNextEpisode else { return }
        countdownTask?.cancel()
        countdownTask = Task { [weak self] in
            for left in stride(from: 8, through: 1, by: -1) {
                self?.upNextCountdown = left
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
            self?.upNextCountdown = nil
            self?.playNextEpisode()
        }
    }

    /// IMDb rating and details (when an OMDb key is set), looked up once the file opens.
    private(set) var facts: MovieFacts?
    /// "1080p", "DD+ 5.1", "Dual Audio", "H.264", "WEB", "Netflix".
    private(set) var releaseBadges: [String] = []

    /// Zoom to Fill is on (remembered for every video).
    var zoomToFill: Bool { AppSettings.shared.zoomToFill }
    /// Where the picture is inside the video frame once black bars are found (nil until looked).
    private(set) var pictureArea: CGRect?
    @ObservationIgnored private var lookingForBars = false

    /// The part of the frame to show: just the picture when Zoom to Fill is on and bars were found.
    var visibleArea: CGRect? { zoomToFill ? pictureArea : nil }

    func toggleZoomToFill() {
        AppSettings.shared.zoomToFill.toggle()
        guard zoomToFill else { showToast("Zoom to Fill: Off"); return }
        if let area = pictureArea {
            showToast(area == BlackBars.full ? "Zoom to Fill: no black bars in this video" : "Zoom to Fill: On")
        } else {
            showToast("Zoom to Fill: looking for black bars…")
            findBlackBars(announce: true)
        }
    }

    /// Looks at a few frames through the film (in the background) to find black bars.
    private func findBlackBars(announce: Bool) {
        guard !lookingForBars, pictureArea == nil, let media, let index = media.videoStream?.index else { return }
        lookingForBars = true
        let url = self.url, duration = media.duration
        Task.detached(priority: .utility) { [weak self] in
            let area = BlackBars.detect(url: url, streamIndex: index, duration: duration) ?? BlackBars.full
            await MainActor.run {
                guard let self else { return }
                self.lookingForBars = false
                self.pictureArea = area
                Log.video.notice("Picture area: \(NSStringFromRect(area), privacy: .public)")
                if announce, self.zoomToFill {
                    self.showToast(area == BlackBars.full ? "Zoom to Fill: no black bars in this video" : "Zoom to Fill: On")
                }
            }
        }
    }

    func setSpeed(_ value: Float) {
        speed = value
        engine.setSpeed(value)
        showToast("Speed \(Self.speedLabel(value))")
        onTransportChange?()
    }

    static let speeds: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2]

    static func speedLabel(_ v: Float) -> String {
        v == v.rounded() ? "\(Int(v))×" : String(format: "%g×", v)
    }

    // MARK: - Audio tracks

    func selectAudio(_ index: Int) {
        guard index != selectedAudioIndex, let track = audioTracks.first(where: { $0.index == index }) else { return }
        selectedAudioIndex = index
        engine.selectAudio(streamIndex: index)
        updateAudioRoute()
        showToast("Audio: \(TrackLabels.menuTitle(track))")
        history?.record(identity: identity, url: url, title: url.deletingPathExtension().lastPathComponent,
                        position: engine.currentTime, duration: duration, audioStreamIndex: index)
    }

    // MARK: - Sound (Apple Spatial Audio / Virtual Surround / Stereo)

    /// Changes the Sound setting (for every player) from the audio menu.
    func setAudioMode(_ mode: AudioMode) {
        AppSettings.shared.audioMode = mode
        showToast(mode == .auto ? "Sound: Auto · \(audioRendering.label)" : "Sound: \(mode.label)")
    }

    /// "Use Virtual Surround" on the banner: remembered for this device.
    func acceptVirtualSurroundOffer() {
        guard let device = virtualSurroundOffer else { return }
        AppSettings.shared.remember(device, virtualSurround: true)
        showToast("Virtual Surround on for \(device.name)")
    }

    /// "No Thanks": keep Apple's processing for this device, and don't ask again.
    func declineVirtualSurroundOffer() {
        guard let device = virtualSurroundOffer else { return }
        AppSettings.shared.remember(device, virtualSurround: false)
    }

    /// ✕: ask again next time Reel is launched.
    func dismissVirtualSurroundOffer() {
        guard let device = virtualSurroundOffer else { return }
        AppSettings.shared.dismissOffer(for: device.uid)
    }

    private func observeAudioRouting() {
        AudioOutputMonitor.shared.start()
        let nc = NotificationCenter.default
        for name in [AudioOutputMonitor.didChangeNotification, AppSettings.audioRoutingDidChange] {
            routeObservers.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateAudioRoute() }
            })
        }
    }

    /// Re-decides the audio path after a device, setting or track change.
    private func updateAudioRoute() {
        let settings = AppSettings.shared
        let device = AudioOutputMonitor.shared.device
        outputDevice = device
        let channels = audioTracks.first { $0.index == selectedAudioIndex }?.audio?.channels ?? 0
        let inputs = AudioRouteTracker.Inputs(
            mode: settings.audioMode, device: device,
            remembered: device.flatMap { settings.rememberedVirtualSurround(for: $0.uid) },
            sourceChannels: channels,
            offerDismissed: device.map { settings.dismissedOffers.contains($0.uid) } ?? false)
        for action in routeTracker.update(inputs) {
            switch action {
            case .render(let rendering):
                audioRendering = rendering
            case .offer(let device):
                virtualSurroundOffer = device
            case .withdrawOffer:
                virtualSurroundOffer = nil
            case .announce(let message):
                showToast(message)
            }
        }
        // The engine ignores repeats; room ambience only rebuilds the Virtual Surround path.
        engine.setAudioRendering(audioRendering, roomAmbience: settings.virtualSurroundRoom)
    }

    /// A key: next audio track.
    func cycleAudio() {
        guard audioTracks.count > 1 else {
            if let only = audioTracks.first { showToast("Audio: \(TrackLabels.menuTitle(only))") }
            return
        }
        let i = audioTracks.firstIndex { $0.index == selectedAudioIndex } ?? -1
        selectAudio(audioTracks[(i + 1) % audioTracks.count].index)
    }

    // MARK: - History

    /// Saves the resume point (every 10 s of playback, and on pause / close / end).
    private func recordProgress(force: Bool = false) {
        guard let history, duration > 0, status != .opening else { return }
        let t = status == .ended ? duration : engine.currentTime
        guard force || abs(t - lastRecorded) >= 10 || status != .playing else { return }
        lastRecorded = t
        history.record(identity: identity, url: url, title: url.deletingPathExtension().lastPathComponent,
                       position: t, duration: duration)
    }

    func setVolume(_ value: Float) {
        volume = min(max(0, value), 1)
        engine.audioRenderer.volume = volume
        if volume > 0 && isMuted { setMuted(false) }
    }

    func setMuted(_ muted: Bool) {
        isMuted = muted
        engine.audioRenderer.isMuted = muted
    }

    // MARK: - Subtitles

    /// Seconds to show subtitles later (+) or earlier (−) than the file says; remembered per file.
    private(set) var subtitleDelay: Double = 0

    func shiftSubtitles(by seconds: Double) {
        setSubtitleDelay(((subtitleDelay + seconds) * 10).rounded() / 10)
    }

    func setSubtitleDelay(_ value: Double) {
        subtitleDelay = value
        SubtitleDelays.set(value, for: identity)
        showToast(value == 0 ? "Subtitle timing: as in the file"
                  : String(format: "Subtitles %.1f s %@", abs(value), value > 0 ? "later" : "earlier"))
    }

    @ObservationIgnored private var userChoseSubtitles = false

    /// Re-applies the subtitle choice made for this file last time.
    private func applySubtitlePreference() {
        if preferences.subtitlesOff {
            userChoseSubtitles = true
            selectedSubtitleID = nil
            subtitles?.select(nil)
        } else if let id = preferences.subtitleTrackID, subtitleTracks.contains(where: { $0.id == id }) {
            userChoseSubtitles = true
            selectedSubtitleID = id
            subtitles?.select(id)
        }
    }

    /// External files load in the background. One placed next to the video is shown
    /// automatically unless something else was already selected.
    private func subtitleTracksChanged() {
        subtitleTracks = subtitles?.tracks ?? []
        // A remembered external track can only be applied once its file has loaded.
        if !userChoseSubtitles, !preferences.subtitlesOff, let id = preferences.subtitleTrackID,
           subtitleTracks.contains(where: { $0.id == id }) {
            applySubtitlePreference()
            return
        }
        let audioLanguage = audioTracks.first { $0.index == selectedAudioIndex }?.language
        if selectedSubtitleID == nil, !userChoseSubtitles,
           let external = subtitleTracks.first(where: {
               $0.isExternal && AppSettings.shared.languagePreferences.autoSelectsExternal($0, audioLanguage: audioLanguage)
           }) {
            selectedSubtitleID = external.id
            subtitles?.select(external.id)
        }
    }

    func selectSubtitle(_ id: String?) {
        userChoseSubtitles = true
        history?.record(identity: identity, url: url, title: url.deletingPathExtension().lastPathComponent,
                        position: engine.currentTime, duration: duration, subtitleTrackID: .some(id))
        selectedSubtitleID = id
        subtitles?.select(id)
        let title = subtitleTracks.first { $0.id == id }?.menuTitle
        showToast(title.map { "Subtitles: \($0)" } ?? "Subtitles off")
    }

    /// Loads a subtitle file that was just downloaded (or picked) and switches to it.
    func addSubtitleFile(_ url: URL) async throws {
        guard let subtitles else { return }
        let video = self.url
        let candidate = Self.subtitleCandidate(url, video: video)
        let id = try await Task.detached(priority: .userInitiated) { try subtitles.addExternal(candidate) }.value
        subtitleTracks = subtitles.tracks
        selectSubtitle(id)
    }

    private nonisolated static func subtitleCandidate(_ url: URL, video: URL) -> ExternalSubtitles.Candidate {
        let base = video.deletingPathExtension().lastPathComponent.lowercased()
        let stem = url.deletingPathExtension().lastPathComponent.lowercased()
        let tags = stem.hasPrefix(base) ? stem.dropFirst(base.count).split(separator: ".").map(String.init) : []
        return ExternalSubtitles.candidate(url: url, tags: tags)
    }

    /// S key: off → track 1 → track 2 … → off.
    func cycleSubtitles() {
        let ids: [String?] = [nil] + subtitleTracks.map(\.id)
        let current = ids.firstIndex(where: { $0 == selectedSubtitleID }) ?? 0
        selectSubtitle(ids[(current + 1) % ids.count])
    }

    func showToast(_ message: String) {
        toast = message
        toastTask?.cancel()
        toastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { self?.toast = nil }
        }
    }

    func close() {
        sleepTask?.cancel()
        countdownTask?.cancel()
        recordProgress(force: true)
        history?.saveNow()
        sleepAssertion.release()
        volumeObservers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        volumeObservers.removeAll()
        routeObservers.forEach(NotificationCenter.default.removeObserver)
        routeObservers.removeAll()
        engine.close()
    }

    /// When the drive holding the file is ejected or unplugged: release the file (so the eject
    /// isn't blocked by "in use") and say what happened instead of failing with a read error.
    private func observeVolumeUnmounts() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willUnmountNotification, NSWorkspace.didUnmountNotification] {
            volumeObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let volume = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL else { return }
                MainActor.assumeIsolated { self?.volumeWillDisappear(volume) }
            })
        }
    }

    private func volumeWillDisappear(_ volume: URL) {
        let volumePath = volume.standardizedFileURL.path
        let filePath = url.standardizedFileURL.path
        guard volumePath != "/", filePath.hasPrefix(volumePath.hasSuffix("/") ? volumePath : volumePath + "/") else { return }
        if case .failed = status { return }
        Log.playback.notice("Volume \(volumePath, privacy: .public) is going away; closing \(self.url.lastPathComponent, privacy: .public)")
        sleepAssertion.release()
        engine.close()
        status = .failed("The drive “\(volume.lastPathComponent)” was disconnected. Reconnect it and open the file again.")
        isBuffering = false
    }

    // MARK: - Engine events

    private var canControl: Bool {
        switch status {
        case .opening, .failed: return false
        default: return true
        }
    }

    private func handle(_ event: PlaybackEngine.Event) {
        switch event {
        case .opened(let media):
            self.media = media
            duration = media.duration
            videoRenderPath = media.videoRenderPath
            audioRenderPath = media.audioRenderPath
            subtitles = media.subtitles
            media.subtitles.onTracksChanged = { [weak self] in
                Task { @MainActor in self?.subtitleTracksChanged() }
            }
            subtitleTracks = media.subtitles.tracks
            selectedSubtitleID = media.defaultSubtitleID
            audioTracks = media.info.audioStreams
            if zoomToFill { findBlackBars(announce: false) }
            releaseBadges = ReleaseBadges.badges(fileName: url.lastPathComponent, info: media.info)
            if let v = media.videoStream, let details = v.video {
                grabber = FrameGrabber(url: url, streamIndex: v.index, details: details)
            }
            if isEpisode {
                intro = Episodes.intro(series: movieTitle.name)
                nextEpisode = Episodes.next(after: url, in: Episodes.candidates(near: url))
            }
            let title = movieTitle
            Task { [weak self] in
                let facts = await IMDbRatings.facts(for: title)
                self?.facts = facts
            }
            selectedAudioIndex = media.audioStream?.index
            updateAudioRoute()
            applySubtitlePreference()
            subtitleTracksChanged()
            onTransportChange?()
            status = wantsPlay ? .playing : .paused
            updateSleepAssertion()
            onOpened?(media)
        case .buffering(let buffering):
            isBuffering = buffering
        case .time(let t):
            if scrubPosition == nil { currentTime = min(t, duration > 0 ? duration : t) }
            if status == .playing { recordProgress() }
            if let r = resumedFrom, t > r + 8 { resumedFrom = nil }
        case .seekCompleted:
            break
        case .ended:
            currentTime = duration
            status = .ended
            updateSleepAssertion()
            recordProgress(force: true)
            onTransportChange?()
            startUpNextCountdown()
        case .failed(let message):
            status = .failed(message)
            isBuffering = false
            updateSleepAssertion()
        case .warning(let message):
            warning = message
        case .renderPaths(let video, let audio):
            videoRenderPath = video
            audioRenderPath = audio
        }
    }

    private func updateSleepAssertion() {
        if status == .playing { sleepAssertion.acquire() } else { sleepAssertion.release() }
    }

    private func clamp(_ t: Double) -> Double {
        duration > 0 ? min(max(0, t), duration) : max(0, t)
    }
}

/// Per-file subtitle timing fixes.
enum SubtitleDelays {
    private static let key = "subtitles.delays"
    static func value(for identity: FileIdentity) -> Double {
        (UserDefaults.standard.dictionary(forKey: key)?[identity.key] as? Double) ?? 0
    }
    static func set(_ value: Double, for identity: FileIdentity) {
        var all = UserDefaults.standard.dictionary(forKey: key) ?? [:]
        all[identity.key] = value == 0 ? nil : value
        UserDefaults.standard.set(all, forKey: key)
    }
}
