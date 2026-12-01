import Foundation

/// Which audio and subtitles to pick for a film nobody chose tracks for yet ("always Hindi audio",
/// "English subtitles when the audio isn't English").
struct LanguagePreferences: Equatable, Sendable {
    enum SubtitleMode: String, CaseIterable, Identifiable, Sendable {
        case automatic, always, whenForeign, off
        var id: String { rawValue }
        var label: String {
            switch self {
            case .automatic: "Automatic (as the file suggests)"
            case .always: "Always"
            case .whenForeign: "When the audio is in another language"
            case .off: "Off (only forced subtitles)"
            }
        }
    }

    /// ISO 639-2 ("hin"), nil = the file's default track.
    var audioLanguage: String?
    var subtitleMode: SubtitleMode = .automatic
    var subtitleLanguage: String?

    /// Any language code ("hi", "hin", "pt-br") as lower-case ISO 639-2 ("hin", "por").
    static func normalize(_ code: String?) -> String? {
        guard let code, !code.isEmpty else { return nil }
        let base = code.lowercased().split(separator: "-").first.map(String.init) ?? ""
        guard !["und", "unk", "mis", "zxx", ""].contains(base) else { return nil }
        if base.count == 3 {
            // Bibliographic codes some files use.
            let terminology = ["ger": "deu", "fre": "fra", "chi": "zho", "dut": "nld", "per": "fas", "cze": "ces", "gre": "ell"]
            return terminology[base] ?? base
        }
        return Locale.LanguageCode(base).identifier(.alpha3) ?? base
    }

    static func same(_ a: String?, _ b: String?) -> Bool {
        guard let x = normalize(a), let y = normalize(b) else { return false }
        return x == y
    }

    /// The audio track in the preferred language (the file's default among them, else the one
    /// with the most channels), or nil to keep the file's choice.
    func audio(in streams: [StreamInfo]) -> StreamInfo? {
        guard let want = audioLanguage else { return nil }
        let matches = streams.filter { Self.same($0.language, want) }
        return matches.first(where: \.isDefault)
            ?? matches.max { ($0.audio?.channels ?? 0) < ($1.audio?.channels ?? 0) }
    }

    /// The subtitle track to show at the start, or nil for none. `fallback` is the file's own
    /// suggestion (forced subtitles in the audio language, or the default track).
    func subtitle(_ tracks: [SubtitleTrack], audioLanguage: String?, fallback: SubtitleTrack?) -> SubtitleTrack? {
        let forced = tracks.first { $0.isForced && (Self.same($0.language, audioLanguage) || $0.language == nil) }
        switch subtitleMode {
        case .automatic:
            return fallback
        case .off:
            return forced
        case .always:
            return best(in: tracks) ?? fallback
        case .whenForeign:
            guard let want = subtitleLanguage, !Self.same(audioLanguage, want) else { return forced }
            return best(in: tracks) ?? forced
        }
    }

    /// Full (not forced, preferably not SDH) subtitles in the preferred language.
    private func best(in tracks: [SubtitleTrack]) -> SubtitleTrack? {
        guard let want = subtitleLanguage else { return nil }
        let matches = tracks.filter { !$0.isForced && Self.same($0.language, want) }
        return matches.first { !$0.isHearingImpaired } ?? matches.first
    }

    /// Whether an external subtitle file that just loaded should be switched on by itself.
    func autoSelectsExternal(_ track: SubtitleTrack, audioLanguage: String?) -> Bool {
        switch subtitleMode {
        case .automatic: return true
        case .off: return false
        case .always: return subtitleLanguage == nil || track.language == nil || Self.same(track.language, subtitleLanguage)
        case .whenForeign:
            guard !Self.same(audioLanguage, subtitleLanguage) else { return false }
            return track.language == nil || Self.same(track.language, subtitleLanguage)
        }
    }
}
