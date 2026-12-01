import AppKit
import Observation

/// Posters, ratings and plots for the library, fetched in the background (a few at a time) and
/// kept on disk, so the library looks like a film collection rather than a list of file names.
@MainActor
@Observable
final class MovieInfoStore {
    static let shared = MovieInfoStore()

    /// Facts by the query's cache id.
    private(set) var facts: [String: MovieFacts] = [:]
    /// Posters by IMDb id.
    private(set) var posters: [String: NSImage] = [:]

    @ObservationIgnored private var asked = Set<String>()
    @ObservationIgnored private var running = 0
    @ObservationIgnored private var waiting: [CheckedContinuation<Void, Never>] = []

    var hasKey: Bool { !IMDbRatings.apiKey.isEmpty }

    /// The query for a library card: the film itself, or for an episode, its series.
    static func query(for title: MovieTitle) -> OMDbClient.Query {
        title.episode != nil ? OMDbClient.Query(title: title.name, series: true)
                             : OMDbClient.Query(title: title.name, year: title.year)
    }

    func facts(for title: MovieTitle) -> MovieFacts? {
        let q = Self.query(for: title)
        return facts[IMDbRatings.cacheID(q)] ?? IMDbRatings.cached(q)
    }

    func poster(for title: MovieTitle) -> NSImage? {
        facts(for: title).flatMap { posters[$0.imdbID] }
    }

    /// Fetches facts and poster for the title if they aren't known yet (call from `.task`).
    func load(_ title: MovieTitle) async {
        let q = Self.query(for: title)
        let id = IMDbRatings.cacheID(q)
        var found = facts[id] ?? IMDbRatings.cached(q)
        if found == nil, hasKey, !asked.contains(id) {
            asked.insert(id)
            await slot()
            found = await IMDbRatings.facts(q)
            release()
        }
        guard let found else { return }
        if facts[id] == nil { facts[id] = found }
        await loadPoster(found)
    }

    private func loadPoster(_ f: MovieFacts) async {
        guard posters[f.imdbID] == nil, let url = f.poster else { return }
        let file = Self.posterFolder.appendingPathComponent("\(f.imdbID).jpg")
        if let image = NSImage(contentsOf: file) { posters[f.imdbID] = image; return }
        guard !asked.contains("poster:" + f.imdbID) else { return }
        asked.insert("poster:" + f.imdbID)
        await slot()
        defer { release() }
        guard let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200, let image = NSImage(data: data) else { return }
        try? FileManager.default.createDirectory(at: Self.posterFolder, withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
        posters[f.imdbID] = image
    }

    nonisolated static var posterFolder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("app.reel.player/Posters", isDirectory: true)
    }

    // At most four requests at once, so a big library doesn't flood OMDb.
    private func slot() async {
        if running < 4 { running += 1; return }
        await withCheckedContinuation { waiting.append($0) }
    }

    private func release() {
        if waiting.isEmpty { running -= 1 } else { waiting.removeFirst().resume() }
    }
}
