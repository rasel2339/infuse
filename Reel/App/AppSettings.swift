import Foundation
import Observation

/// User preferences, persisted in UserDefaults.
@MainActor
@Observable
final class AppSettings {
    static let shared = AppSettings()

    enum SubtitleBackground: String, CaseIterable, Identifiable {
        case none, translucent, opaque
        var id: String { rawValue }
        var label: String {
            switch self {
            case .none: return "None (outline only)"
            case .translucent: return "Translucent box"
            case .opaque: return "Solid box"
            }
        }
    }

    /// Multiplies subtitle text size (0.5 … 2.0).
    var subtitleScale: Double {
        didSet { defaults.set(subtitleScale, forKey: Keys.subtitleScale) }
    }
    var subtitleBackground: SubtitleBackground {
        didSet { defaults.set(subtitleBackground.rawValue, forKey: Keys.subtitleBackground) }
    }
    /// Extra distance from the bottom of the picture, as a fraction of its height.
    var subtitleBottomOffset: Double {
        didSet { defaults.set(subtitleBottomOffset, forKey: Keys.subtitleBottomOffset) }
    }

    // MARK: Controls

    /// Swipe left/right on a trackpad or Magic Mouse to go back/forward.
    var swipeToSeek: Bool {
        didSet { defaults.set(swipeToSeek, forKey: Keys.swipeToSeek) }
    }
    /// Seconds per swipe step.
    var swipeSeekStep: Int {
        didSet { defaults.set(swipeSeekStep, forKey: Keys.swipeSeekStep) }
    }
    static let swipeSeekSteps = [5, 10, 15, 30, 60]
    /// Scroll up/down (wheel, trackpad, Magic Mouse) to change the volume.
    var scrollForVolume: Bool {
        didSet { defaults.set(scrollForVolume, forKey: Keys.scrollForVolume) }
    }
    /// Single-click on the picture plays/pauses (off by default; double-click is full screen).
    var clickToPlayPause: Bool {
        didSet { defaults.set(clickToPlayPause, forKey: Keys.clickToPlayPause) }
    }

    /// Zoom to Fill: cut off black bars that are part of the video so the picture fills the
    /// screen's height (never crops the picture itself). Toggled from the player.
    var zoomToFill: Bool {
        didSet { defaults.set(zoomToFill, forKey: Keys.zoomToFill) }
    }
    /// Preferred audio and subtitle languages for films without a remembered choice.
    var preferredAudioLanguage: String {
        didSet { defaults.set(preferredAudioLanguage, forKey: Keys.preferredAudioLanguage) }
    }
    var subtitleMode: LanguagePreferences.SubtitleMode {
        didSet { defaults.set(subtitleMode.rawValue, forKey: Keys.subtitleMode) }
    }
    var preferredSubtitleLanguage: String {
        didSet { defaults.set(preferredSubtitleLanguage, forKey: Keys.preferredSubtitleLanguage) }
    }
    var languagePreferences: LanguagePreferences {
        LanguagePreferences(audioLanguage: LanguagePreferences.normalize(preferredAudioLanguage),
                            subtitleMode: subtitleMode,
                            subtitleLanguage: LanguagePreferences.normalize(preferredSubtitleLanguage))
    }

    /// Clear Dialogue / Night Mode / Louder (kept until turned off).
    var soundEnhancement: SoundEnhancement {
        didSet { defaults.set(soundEnhancement.rawValue, forKey: Keys.soundEnhancement) }
    }

    /// Start the next episode a few seconds after one ends.
    var autoplayNextEpisode: Bool {
        didSet { defaults.set(autoplayNextEpisode, forKey: Keys.autoplayNextEpisode) }
    }
    /// IMDb rating, genre and release tags ("1080p", "DD+ 5.1", "Netflix") under the title.
    var showMovieInfo: Bool {
        didSet { defaults.set(showMovieInfo, forKey: Keys.showMovieInfo) }
    }

    // MARK: Audio

    /// Posted (on main) when anything that decides the audio path changes: the sound mode, room
    /// ambience, a remembered headphone answer, or an offer dismissed for this session.
    static let audioRoutingDidChange = Notification.Name("ReelAudioRoutingDidChange")

    var audioMode: AudioMode {
        didSet { defaults.set(audioMode.rawValue, forKey: Keys.audioMode); audioRoutingChanged() }
    }
    /// A little room reverb in Virtual Surround (helps the sound feel outside your head).
    var virtualSurroundRoom: Bool {
        didSet { defaults.set(virtualSurroundRoom, forKey: Keys.virtualSurroundRoom); audioRoutingChanged() }
    }

    /// The answer to "Use Virtual Surround for …?" for one output device.
    struct RememberedDevice: Codable, Identifiable, Equatable {
        var uid: String
        var name: String
        var virtualSurround: Bool
        var id: String { uid }
    }

    private(set) var rememberedDevices: [RememberedDevice] {
        didSet {
            if let data = try? JSONEncoder().encode(rememberedDevices) { defaults.set(data, forKey: Keys.rememberedDevices) }
            audioRoutingChanged()
        }
    }
    /// Devices whose Virtual Surround offer was closed with ✕ (asked again next launch).
    private(set) var dismissedOffers: Set<String> = []

    func rememberedVirtualSurround(for uid: String) -> Bool? {
        rememberedDevices.first { $0.uid == uid }?.virtualSurround
    }

    func remember(_ device: AudioOutputDevice, virtualSurround: Bool) {
        var list = rememberedDevices.filter { $0.uid != device.uid }
        list.append(RememberedDevice(uid: device.uid, name: device.name, virtualSurround: virtualSurround))
        rememberedDevices = list
    }

    func forgetDevice(_ uid: String) {
        rememberedDevices.removeAll { $0.uid == uid }
    }

    func dismissOffer(for uid: String) {
        dismissedOffers.insert(uid)
        audioRoutingChanged()
    }

    private func audioRoutingChanged() {
        NotificationCenter.default.post(name: Self.audioRoutingDidChange, object: self)
    }

    @ObservationIgnored private let defaults = UserDefaults.standard

    private enum Keys {
        static let subtitleScale = "subtitles.scale"
        static let subtitleBackground = "subtitles.background"
        static let subtitleBottomOffset = "subtitles.bottomOffset"
        static let audioMode = "audio.mode"
        static let virtualSurroundRoom = "audio.virtualSurroundRoom"
        static let rememberedDevices = "audio.rememberedDevices"
        static let swipeToSeek = "controls.swipeToSeek"
        static let swipeSeekStep = "controls.swipeSeekStep"
        static let scrollForVolume = "controls.scrollForVolume"
        static let clickToPlayPause = "controls.clickToPlayPause"
        static let zoomToFill = "video.zoomToFill"
        static let showMovieInfo = "player.showMovieInfo"
        static let autoplayNextEpisode = "player.autoplayNextEpisode"
        static let soundEnhancement = "audio.enhancement"
        static let preferredAudioLanguage = "languages.audio"
        static let subtitleMode = "languages.subtitleMode"
        static let preferredSubtitleLanguage = "languages.subtitles"
    }

    private init() {
        let d = UserDefaults.standard
        subtitleScale = d.object(forKey: Keys.subtitleScale) as? Double ?? 1.0
        subtitleBackground = SubtitleBackground(rawValue: d.string(forKey: Keys.subtitleBackground) ?? "") ?? .none
        subtitleBottomOffset = d.object(forKey: Keys.subtitleBottomOffset) as? Double ?? 0.0
        swipeToSeek = d.object(forKey: Keys.swipeToSeek) as? Bool ?? true
        swipeSeekStep = d.object(forKey: Keys.swipeSeekStep) as? Int ?? 10
        scrollForVolume = d.object(forKey: Keys.scrollForVolume) as? Bool ?? true
        clickToPlayPause = d.bool(forKey: Keys.clickToPlayPause)
        zoomToFill = d.bool(forKey: Keys.zoomToFill)
        showMovieInfo = d.object(forKey: Keys.showMovieInfo) as? Bool ?? true
        autoplayNextEpisode = d.object(forKey: Keys.autoplayNextEpisode) as? Bool ?? true
        soundEnhancement = SoundEnhancement(rawValue: d.string(forKey: Keys.soundEnhancement) ?? "") ?? .off
        preferredAudioLanguage = d.string(forKey: Keys.preferredAudioLanguage) ?? ""
        subtitleMode = LanguagePreferences.SubtitleMode(rawValue: d.string(forKey: Keys.subtitleMode) ?? "") ?? .automatic
        preferredSubtitleLanguage = d.string(forKey: Keys.preferredSubtitleLanguage) ?? "en"
        audioMode = AudioMode(rawValue: d.string(forKey: Keys.audioMode) ?? "") ?? .auto
        virtualSurroundRoom = d.bool(forKey: Keys.virtualSurroundRoom)
        rememberedDevices = d.data(forKey: Keys.rememberedDevices)
            .flatMap { try? JSONDecoder().decode([RememberedDevice].self, from: $0) } ?? []
    }

    var subtitleStyle: SubtitleRenderer.Style {
        SubtitleRenderer.Style(scale: subtitleScale, background: subtitleBackground, bottomOffset: subtitleBottomOffset)
    }
}
