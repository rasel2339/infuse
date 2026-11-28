import XCTest
@testable import Reel

/// Serves canned responses for api.opensubtitles.com and records the requests.
final class FakeOpenSubtitles: URLProtocol {
    nonisolated(unsafe) static var requests: [URLRequest] = []
    nonisolated(unsafe) static var bodies: [String: Data] = [:]
    nonisolated(unsafe) static var handler: ((URLRequest) -> (Int, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        var r = request
        if r.httpBody == nil, let stream = r.httpBodyStream {
            stream.open()
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let n = stream.read(&buffer, maxLength: buffer.count)
                if n <= 0 { break }
                data.append(buffer, count: n)
            }
            stream.close()
            r.httpBody = data
        }
        Self.requests.append(r)
        let (status, body) = Self.handler?(r) ?? (404, Data())
        let response = HTTPURLResponse(url: r.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}

    static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FakeOpenSubtitles.self]
        return URLSession(configuration: config)
    }
}

final class SubtitleDownloadTests: XCTestCase {
    override func setUp() {
        FakeOpenSubtitles.requests = []
        FakeOpenSubtitles.handler = nil
    }

    // MARK: Movie hash

    func testMovieHashOfZeroesIsTheFileSize() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hash-\(UUID()).bin")
        try Data(count: 200_000).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(try MovieHash.compute(url), String(format: "%016llx", 200_000))
    }

    func testMovieHashAddsLittleEndianWordsOfHeadAndTail() {
        var head = Data(count: MovieHash.chunk), tail = Data(count: MovieHash.chunk)
        head[0] = 0x01                     // word 1
        head[8] = 0x00; head[9] = 0x01     // 0x100
        tail[MovieHash.chunk - 1] = 0x80   // top byte of the last word
        let hash = MovieHash.compute(size: 10, head: head, tail: tail)
        XCTAssertEqual(hash, "800000000000010b")   // 0x8000000000000000 + 0x100 + 1 + 10
    }

    func testMovieHashWrapsAround() {
        let ones = Data(repeating: 0xFF, count: 8) + Data(count: MovieHash.chunk - 8)
        XCTAssertEqual(MovieHash.compute(size: 2, head: ones, tail: Data(count: MovieHash.chunk)), "0000000000000001")
    }

    func testTinyFilesCannotBeHashed() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tiny-\(UUID()).bin")
        try Data(count: 100).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertThrowsError(try MovieHash.compute(url)) { XCTAssertEqual($0 as? MovieHash.HashError, .tooSmall) }
    }

    // MARK: Requests and parsing

    func testSearchURLIsSortedAndLowercase() {
        let client = OpenSubtitlesClient(apiKey: "k")
        let url = client.searchURL(.init(text: "Blade Runner 2099", movieHash: "ABCDEF0123456789",
                                         languages: ["HI", "en"], year: nil, season: 1, episode: 6))
        XCTAssertEqual(url.absoluteString,
                       "https://api.opensubtitles.com/api/v1/subtitles?episode_number=6&languages=en,hi&moviehash=abcdef0123456789&query=blade%20runner%202099&season_number=1")
    }

    private let searchJSON = Data("""
    {"total_count":2,"data":[
      {"id":"1","type":"subtitle","attributes":{"language":"en","release":"Movie.2026.1080p.WEB","download_count":900,
        "hearing_impaired":false,"moviehash_match":false,"machine_translated":false,"ai_translated":false,
        "feature_details":{"title":"Movie","year":2026},"files":[{"file_id":111,"file_name":"Movie.en.srt"}]}},
      {"id":"2","type":"subtitle","attributes":{"language":"en","release":"Movie.2026.2160p.EXACT","download_count":5,
        "hearing_impaired":true,"moviehash_match":true,"files":[{"file_id":222,"file_name":"exact.srt"}]}},
      {"id":"3","type":"subtitle","attributes":{"language":"en","release":"no files","files":[]}}
    ]}
    """.utf8)

    func testParseSearch() throws {
        let results = try OpenSubtitlesClient.parseSearch(searchJSON)
        XCTAssertEqual(results.map(\.fileID), [111, 222])
        XCTAssertEqual(results[0].featureTitle, "Movie")
        XCTAssertEqual(results[0].featureYear, 2026)
        XCTAssertTrue(results[1].matchesFile)
        XCTAssertTrue(results[1].hearingImpaired)
    }

    func testMergePutsHashMatchesFirstAndDropsDuplicates() throws {
        let results = try OpenSubtitlesClient.parseSearch(searchJSON)
        let merged = OpenSubtitlesClient.merge(results, results)
        XCTAssertEqual(merged.map(\.fileID), [222, 111])
    }

    func testErrorsAreReadable() {
        XCTAssertEqual(OpenSubtitlesClient.error(status: 406, body: Data(#"{"message":"You have downloaded your allowed 5 subtitles for 24h"}"#.utf8)).message,
                       "You have downloaded your allowed 5 subtitles for 24h")
        XCTAssertTrue(OpenSubtitlesClient.error(status: 401, body: Data()).message.contains("API key"))
    }

    // MARK: End to end against a fake server

    func testLoginSearchAndDownload() async throws {
        FakeOpenSubtitles.handler = { r in
            switch (r.httpMethod, r.url!.host, r.url!.path) {
            case ("POST", "api.opensubtitles.com", "/api/v1/login"):
                return (200, Data(#"{"token":"TOKEN","base_url":"vip-api.opensubtitles.com","status":200}"#.utf8))
            case ("GET", "vip-api.opensubtitles.com", "/api/v1/subtitles"):
                return (200, self.searchJSON)
            case ("POST", "vip-api.opensubtitles.com", "/api/v1/download"):
                return (200, Data(#"{"link":"https://dl.example.org/file/222","file_name":"exact.srt","remaining":19}"#.utf8))
            case ("GET", "dl.example.org", _):
                return (200, Data("1\n00:00:01,000 --> 00:00:02,000\nHello\n".utf8))
            default:
                return (404, Data())
            }
        }
        var client = OpenSubtitlesClient(apiKey: "KEY", session: FakeOpenSubtitles.session())
        let login = try await client.login(username: "me", password: "pw")
        client.token = login.token
        client.host = login.host
        XCTAssertEqual(login.host, "vip-api.opensubtitles.com")

        let results = try await client.search(.init(movieHash: "0123456789abcdef", languages: ["en"]))
        XCTAssertEqual(results.count, 2)
        let file = try await client.download(fileID: 222)
        XCTAssertEqual(String(decoding: file.data, as: UTF8.self).contains("Hello"), true)
        XCTAssertEqual(file.fileName, "exact.srt")
        XCTAssertEqual(file.remaining, 19)

        let apiRequests = FakeOpenSubtitles.requests.filter { $0.url?.host?.hasSuffix("opensubtitles.com") == true }
        XCTAssertEqual(apiRequests.count, 3)
        for r in apiRequests {
            XCTAssertEqual(r.value(forHTTPHeaderField: "Api-Key"), "KEY")
            XCTAssertTrue(r.value(forHTTPHeaderField: "User-Agent")?.hasPrefix("Video player v") == true)
        }
        XCTAssertNil(apiRequests[0].value(forHTTPHeaderField: "Authorization"))
        XCTAssertEqual(apiRequests[2].value(forHTTPHeaderField: "Authorization"), "Bearer TOKEN")
        let body = try JSONSerialization.jsonObject(with: apiRequests[2].httpBody ?? Data()) as? [String: Any]
        XCTAssertEqual(body?["file_id"] as? Int, 222)
        // The file itself is fetched without the API key.
        XCTAssertNil(FakeOpenSubtitles.requests.last?.value(forHTTPHeaderField: "Api-Key"))
    }

    func testQuotaErrorIsReported() async {
        FakeOpenSubtitles.handler = { _ in (406, Data(#"{"message":"Download limit reached","remaining":0}"#.utf8)) }
        let client = OpenSubtitlesClient(apiKey: "KEY", session: FakeOpenSubtitles.session())
        do {
            _ = try await client.download(fileID: 1)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error.localizedDescription, "Download limit reached")
        }
    }

    // MARK: Saving

    @MainActor
    func testSavedNextToVideoWithThreeLetterLanguage() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("subs-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let video = dir.appendingPathComponent("Gunmaaster G9 (2026) Hindi HDTC.mkv")

        let first = try SubtitleDownloads.save(Data("x".utf8), for: video, language: "hi", fileName: "whatever.srt")
        XCTAssertEqual(first.lastPathComponent, "Gunmaaster G9 (2026) Hindi HDTC.hin.srt")
        let second = try SubtitleDownloads.save(Data("y".utf8), for: video, language: "hi", fileName: nil)
        XCTAssertEqual(second.lastPathComponent, "Gunmaaster G9 (2026) Hindi HDTC.hin.2.srt")
        let english = SubtitleDownloads.destination(for: video, language: "en", fileExtension: "exe")
        XCTAssertEqual(english.lastPathComponent, "Gunmaaster G9 (2026) Hindi HDTC.eng.srt")

        // And they're picked up the next time the video opens: Hindi, not "hearing impaired".
        let found = ExternalSubtitles.find(for: video, in: dir)
        XCTAssertEqual(found.count, 2)
        XCTAssertTrue(found.allSatisfy { $0.language == "hin" && !$0.hearingImpaired })
    }

    func testLanguageTags() {
        XCTAssertEqual(SubtitleDownloads.fileLanguageTag("en"), "eng")
        XCTAssertEqual(SubtitleDownloads.fileLanguageTag("bn"), "ben")
        XCTAssertEqual(SubtitleDownloads.fileLanguageTag("pt-br"), "por")
        XCTAssertEqual(SubtitleDownloads.fileLanguageTag(""), "und")
    }

    func testEpisodeNumbersFromTitle() {
        let t = MovieTitle(fileName: "Blade.Runner.2099.S01E06.Kill.The.Killers.1080p.mkv")
        XCTAssertEqual(SubtitleDownloadModel.season(t), 1)
        XCTAssertEqual(SubtitleDownloadModel.episode(t), 6)
    }
}
