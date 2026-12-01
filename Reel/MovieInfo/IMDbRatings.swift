import Foundation

/// IMDb rating and a few facts for the film that's playing, from OMDb (omdbapi.com), which
/// serves IMDb's ratings with a free API key.
struct MovieFacts: Codable, Equatable, Sendable {
    var imdbID: String
    var rating: String?        // "7.4"
    var votes: String?         // "12,345"
    var genre: String?         // "Action, Thriller"
    var runtime: String?       // "128 min"
    var rated: String?         // "PG-13"
    var poster: URL?
    var plot: String?
    var title: String?         // as IMDb writes it
    var year: String?          // "2026" or "2019–2023"

    var imdbURL: URL { URL(string: "https://www.imdb.com/title/\(imdbID)/")! }

    /// "Action, Thriller · 128 min · PG-13"
    var details: String {
        [genre, runtime, rated].compactMap { v in
            guard let v, !v.isEmpty, v != "N/A" else { return nil }
            return v
        }.joined(separator: " · ")
    }
}

struct OMDbClient: Sendable {
    let apiKey: String
    var session: URLSession = .shared

    struct Query: Equatable {
        var title: String
        var year: Int?
        var season: Int?
        var episode: Int?
        /// Look up the series itself (for its poster), not an episode or a film.
        var series = false
    }

    func url(_ q: Query) -> URL {
        var c = URLComponents(string: "https://www.omdbapi.com/")!
        var items = [URLQueryItem(name: "apikey", value: apiKey), URLQueryItem(name: "t", value: q.title)]
        if q.series {
            items.append(URLQueryItem(name: "type", value: "series"))
        } else if let season = q.season, let episode = q.episode {
            items += [URLQueryItem(name: "Season", value: String(season)), URLQueryItem(name: "Episode", value: String(episode))]
        } else {
            if let year = q.year { items.append(URLQueryItem(name: "y", value: String(year))) }
        }
        c.queryItems = items
        return c.url!
    }

    enum LookupError: LocalizedError {
        case message(String)
        var errorDescription: String? { if case .message(let m) = self { return m }; return nil }
    }

    /// The facts, or nil when OMDb doesn't know the title.
    func lookup(_ q: Query) async throws -> MovieFacts? {
        let (data, _) = try await session.data(from: url(q))
        return try Self.parse(data)
    }

    static func parse(_ data: Data) throws -> MovieFacts? {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        guard (json["Response"] as? String)?.lowercased() == "true" else {
            let error = json["Error"] as? String ?? "OMDb didn't answer."
            if error.localizedCaseInsensitiveContains("not found") { return nil }
            throw LookupError.message(error)
        }
        guard let id = json["imdbID"] as? String else { return nil }
        func field(_ k: String) -> String? {
            guard let v = json[k] as? String, v != "N/A", !v.isEmpty else { return nil }
            return v
        }
        return MovieFacts(imdbID: id, rating: field("imdbRating"), votes: field("imdbVotes"),
                          genre: field("Genre"), runtime: field("Runtime"), rated: field("Rated"),
                          poster: field("Poster").flatMap(URL.init(string:)), plot: field("Plot"),
                          title: field("Title"), year: field("Year"))
    }
}

/// The OMDb key (in the keychain) and a small cache so each film is only looked up once.
@MainActor
enum IMDbRatings {
    private static let keyAccount = "omdb-api-key"
    private static let cacheKey = "imdb.cache.v2"

    static var apiKey: String {
        get { Keychain.string(keyAccount) ?? "" }
        set { Keychain.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), for: keyAccount) }
    }

    static func query(for title: MovieTitle) -> OMDbClient.Query {
        OMDbClient.Query(title: title.name, year: title.year,
                         season: SubtitleDownloadModel.season(title), episode: SubtitleDownloadModel.episode(title))
    }

    static func cacheID(_ q: OMDbClient.Query) -> String {
        "\(q.series ? "tv:" : "")\(q.title.lowercased())|\(q.year.map(String.init) ?? "")|\(q.season.map(String.init) ?? "")|\(q.episode.map(String.init) ?? "")"
    }

    private static var cache: [String: MovieFacts] {
        get {
            UserDefaults.standard.data(forKey: cacheKey)
                .flatMap { try? JSONDecoder().decode([String: MovieFacts].self, from: $0) } ?? [:]
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: cacheKey) }
    }

    /// Facts for the film (or the episode), from the cache or OMDb. Nil without a key or when it
    /// isn't found.
    static func facts(for title: MovieTitle) async -> MovieFacts? {
        await facts(query(for: title))
    }

    /// The series an episode belongs to (its poster and overall rating).
    static func seriesFacts(name: String) async -> MovieFacts? {
        await facts(OMDbClient.Query(title: name, series: true))
    }

    /// Already known, without asking OMDb.
    static func cached(_ q: OMDbClient.Query) -> MovieFacts? { cache[cacheID(q)] }

    /// Titles OMDb didn't know, so they aren't asked again during this run.
    private static var misses = Set<String>()

    static func facts(_ q: OMDbClient.Query) async -> MovieFacts? {
        guard !q.title.isEmpty, !misses.contains(cacheID(q)) else { return nil }
        let id = cacheID(q)
        if let cached = cache[id] { return cached }
        let key = apiKey
        guard !key.isEmpty else { return nil }
        do {
            var found = try await OMDbClient(apiKey: key).lookup(q)
            // A year read from a file name is sometimes a year off (festival vs. release).
            if found == nil, let year = q.year, q.season == nil {
                for y in [year - 1, year + 1] where found == nil {
                    var near = q
                    near.year = y
                    found = try await OMDbClient(apiKey: key).lookup(near)
                }
            }
            if let found { cache[id] = found } else { misses.insert(id) }
            return found
        } catch {
            Log.app.error("IMDb rating lookup failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}
