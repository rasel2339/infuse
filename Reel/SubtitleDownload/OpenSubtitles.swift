import Foundation

/// The OpenSubtitles "movie hash": file size plus the 64-bit little-endian words of the first and
/// last 64 KiB, as 16 lowercase hex digits. Identifies one exact release of a video.
enum MovieHash {
    static let chunk = 65_536

    enum HashError: Error, Equatable { case tooSmall }

    static func compute(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        guard size >= UInt64(chunk) else { throw HashError.tooSmall }
        try handle.seek(toOffset: 0)
        let head = try handle.read(upToCount: chunk) ?? Data()
        try handle.seek(toOffset: size - UInt64(chunk))
        let tail = try handle.read(upToCount: chunk) ?? Data()
        return compute(size: size, head: head, tail: tail)
    }

    static func compute(size: UInt64, head: Data, tail: Data) -> String {
        var hash = size
        for block in [head, tail] {
            block.withUnsafeBytes { raw in
                for offset in stride(from: 0, to: raw.count - 7, by: 8) {
                    hash &+= UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: offset, as: UInt64.self))
                }
            }
        }
        return String(format: "%016llx", hash)
    }
}

/// One subtitle file offered by OpenSubtitles.
struct SubtitleSearchResult: Identifiable, Equatable, Sendable {
    let fileID: Int
    let fileName: String?
    let language: String
    let release: String
    let downloads: Int
    let hearingImpaired: Bool
    /// Made for this exact file (its movie hash matched).
    let matchesFile: Bool
    let machineTranslated: Bool
    let featureTitle: String?
    let featureYear: Int?

    var id: Int { fileID }
}

/// Talks to the OpenSubtitles.com REST API (v1): search, optional login, download.
///
/// Every request needs an API key ("consumer"), which the user creates for free at
/// opensubtitles.com. Logging in is optional and raises the daily download limit.
struct OpenSubtitlesClient: Sendable {
    static let defaultHost = "api.opensubtitles.com"

    var apiKey: String
    /// Bearer token from `login`, if the user has an account set up.
    var token: String?
    /// Logged-in users can be sent to a different API host.
    var host = OpenSubtitlesClient.defaultHost
    var session: URLSession = .shared

    struct APIError: LocalizedError, Equatable {
        var status: Int
        var message: String
        var errorDescription: String? { message }
    }

    struct SearchQuery: Equatable {
        var text: String?
        var movieHash: String?
        /// ISO 639-1 codes as OpenSubtitles writes them: "en", "hi", "pt-br" …
        var languages: [String]
        var year: Int?
        var season: Int?
        var episode: Int?
    }

    static var userAgent: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1"
        return "Video player v\(version)"
    }

    // MARK: Requests

    /// The /subtitles URL. Parameters are lowercased and sorted by name, as the API asks
    /// (otherwise it answers with a redirect).
    func searchURL(_ q: SearchQuery) -> URL {
        var items: [String: String] = [:]
        if let text = q.text?.trimmingCharacters(in: .whitespaces), !text.isEmpty { items["query"] = text.lowercased() }
        if let hash = q.movieHash { items["moviehash"] = hash.lowercased() }
        let languages = q.languages.map { $0.lowercased() }.filter { !$0.isEmpty }.sorted()
        if !languages.isEmpty { items["languages"] = languages.joined(separator: ",") }
        if let year = q.year { items["year"] = String(year) }
        if let season = q.season { items["season_number"] = String(season) }
        if let episode = q.episode { items["episode_number"] = String(episode) }
        var c = URLComponents()
        c.scheme = "https"
        c.host = host
        c.path = "/api/v1/subtitles"
        c.queryItems = items.keys.sorted().map { URLQueryItem(name: $0, value: items[$0]) }
        return c.url!
    }

    private func request(_ path: String, method: String = "GET", body: [String: Any]? = nil) -> URLRequest {
        var r = URLRequest(url: URL(string: "https://\(host)/api/v1\(path)")!)
        r.httpMethod = method
        configure(&r)
        if let body {
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        return r
    }

    private func configure(_ r: inout URLRequest) {
        r.setValue(apiKey, forHTTPHeaderField: "Api-Key")
        r.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token { r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
    }

    private func send(_ r: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: r)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw Self.error(status: status, body: data) }
        return data
    }

    static func error(status: Int, body: Data) -> APIError {
        let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        let serverMessage = (json?["message"] as? String) ?? (json?["errors"] as? [String])?.joined(separator: " ")
        let message: String
        switch status {
        case 401, 403:
            message = serverMessage ?? "OpenSubtitles didn't accept the API key or login. Check them in Settings › Subtitle Downloads."
        case 406, 429:
            message = serverMessage ?? "OpenSubtitles download limit reached. Try again later, or log in for a higher limit."
        default:
            message = serverMessage ?? "OpenSubtitles answered with error \(status)."
        }
        return APIError(status: status, message: message)
    }

    // MARK: API

    func search(_ q: SearchQuery) async throws -> [SubtitleSearchResult] {
        var r = URLRequest(url: searchURL(q))
        configure(&r)
        return try Self.parseSearch(await send(r))
    }

    /// Logs in; returns the token and the host to use from now on.
    func login(username: String, password: String) async throws -> (token: String, host: String) {
        let data = try await send(request("/login", method: "POST", body: ["username": username, "password": password]))
        let json = (try JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard let token = json?["token"] as? String else {
            throw APIError(status: 0, message: "OpenSubtitles login gave no token.")
        }
        var newHost = host
        if let base = json?["base_url"] as? String, !base.isEmpty {
            newHost = URL(string: base.contains("://") ? base : "https://\(base)")?.host ?? host
        }
        return (token, newHost)
    }

    /// Asks for a download link and fetches the file. Each call uses one download from the quota.
    func download(fileID: Int) async throws -> (data: Data, fileName: String?, remaining: Int?) {
        let data = try await send(request("/download", method: "POST", body: ["file_id": fileID]))
        let link = try Self.parseDownload(data)
        let (file, response) = try await session.data(from: link.url)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        guard (200..<300).contains(status), !file.isEmpty else {
            throw APIError(status: status, message: "The subtitle file couldn't be downloaded (error \(status)).")
        }
        return (file, link.fileName, link.remaining)
    }

    // MARK: Parsing

    private struct SearchResponse: Decodable {
        struct Item: Decodable {
            struct Attributes: Decodable {
                struct File: Decodable {
                    let file_id: Int
                    let file_name: String?
                }
                struct Feature: Decodable {
                    let title: String?
                    let movie_name: String?
                    let year: Int?
                }
                let language: String?
                let release: String?
                let download_count: Int?
                let hearing_impaired: Bool?
                let moviehash_match: Bool?
                let machine_translated: Bool?
                let ai_translated: Bool?
                let files: [File]?
                let feature_details: Feature?
            }
            let attributes: Attributes
        }
        let data: [Item]?
    }

    static func parseSearch(_ data: Data) throws -> [SubtitleSearchResult] {
        let response = try JSONDecoder().decode(SearchResponse.self, from: data)
        return (response.data ?? []).compactMap { item in
            let a = item.attributes
            guard let file = a.files?.first else { return nil }
            return SubtitleSearchResult(
                fileID: file.file_id, fileName: file.file_name, language: a.language ?? "",
                release: a.release ?? file.file_name ?? "Unknown release", downloads: a.download_count ?? 0,
                hearingImpaired: a.hearing_impaired ?? false, matchesFile: a.moviehash_match ?? false,
                machineTranslated: (a.machine_translated ?? false) || (a.ai_translated ?? false),
                featureTitle: a.feature_details?.title ?? a.feature_details?.movie_name,
                featureYear: a.feature_details?.year)
        }
    }

    static func parseDownload(_ data: Data) throws -> (url: URL, fileName: String?, remaining: Int?) {
        struct Response: Decodable {
            let link: String?
            let file_name: String?
            let remaining: Int?
            let message: String?
        }
        let r = try JSONDecoder().decode(Response.self, from: data)
        guard let link = r.link, let url = URL(string: link) else {
            throw APIError(status: 0, message: r.message ?? "OpenSubtitles gave no download link.")
        }
        return (url, r.file_name, r.remaining)
    }

    /// Puts hash matches first, then the most downloaded; drops duplicates.
    static func merge(_ lists: [SubtitleSearchResult]...) -> [SubtitleSearchResult] {
        var seen = Set<Int>()
        let all = lists.joined().filter { seen.insert($0.fileID).inserted }
        return all.sorted {
            if $0.matchesFile != $1.matchesFile { return $0.matchesFile }
            if $0.machineTranslated != $1.machineTranslated { return !$0.machineTranslated }
            return $0.downloads > $1.downloads
        }
    }
}
