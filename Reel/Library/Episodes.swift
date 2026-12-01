import Foundation

/// Finding the next episode, and remembering where a series' intro is.
enum Episodes {
    /// (season, episode) from a title, e.g. S01E06 → (1, 6).
    static func number(_ t: MovieTitle) -> (season: Int, episode: Int)? {
        guard let s = SubtitleDownloadModel.season(t), let e = SubtitleDownloadModel.episode(t) else { return nil }
        return (s, e)
    }

    /// The file that comes after `current` in the same series: the next episode of the season,
    /// or the first one of the next season. Nil for films or the last episode.
    static func next(after current: URL, in candidates: [URL]) -> URL? {
        let title = MovieTitle(fileName: current.lastPathComponent)
        guard let now = number(title) else { return nil }
        let series = title.name.lowercased()
        let episodes: [(Int, Int, URL)] = candidates.compactMap { url in
            guard url.standardizedFileURL != current.standardizedFileURL, SupportedMedia.isVideo(url) else { return nil }
            let t = MovieTitle(fileName: url.lastPathComponent)
            guard t.name.lowercased() == series, let n = number(t) else { return nil }
            return (n.season, n.episode, url)
        }
        let later = episodes.filter { $0.0 > now.season || ($0.0 == now.season && $0.1 > now.episode) }
        return later.min { ($0.0, $0.1) < ($1.0, $1.1) }?.2
    }

    /// Video files in the same folder as `url` plus the library's videos.
    @MainActor
    static func candidates(near url: URL) -> [URL] {
        let folder = url.deletingLastPathComponent()
        let nearby = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
                                                                   options: [.skipsHiddenFiles])) ?? []
        return nearby + LibraryStore.shared.items.map(\.url)
    }

    // MARK: Intro

    private static let introKey = "series.introMarks"

    /// Where the intro starts and ends in this series' episodes (set once with [ and ]).
    static func intro(series: String) -> ClosedRange<Double>? {
        guard let pair = (UserDefaults.standard.dictionary(forKey: introKey)?[series.lowercased()] as? [Double]),
              pair.count == 2, pair[1] > pair[0] else { return nil }
        return pair[0]...pair[1]
    }

    static func setIntro(series: String, start: Double?, end: Double?) {
        var all = UserDefaults.standard.dictionary(forKey: introKey) ?? [:]
        var pair = (all[series.lowercased()] as? [Double]) ?? [0, 0]
        if let start { pair[0] = start }
        if let end { pair[1] = end }
        all[series.lowercased()] = pair
        UserDefaults.standard.set(all, forKey: introKey)
    }

    static func clearIntro(series: String) {
        var all = UserDefaults.standard.dictionary(forKey: introKey) ?? [:]
        all[series.lowercased()] = nil
        UserDefaults.standard.set(all, forKey: introKey)
    }
}
