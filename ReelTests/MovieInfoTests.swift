import XCTest
@testable import Reel

final class MovieInfoTests: XCTestCase {
    private func info(video: (String, Int, Int), audio: [(codec: String, channels: Int, lang: String?)]) -> MediaInfo {
        var streams: [StreamInfo] = []
        var v = StreamInfo(index: 0, kind: .video, codecName: video.0, codecDisplayName: video.0.uppercased())
        v.video = VideoDetails(width: video.1, height: video.2)
        streams.append(v)
        for (i, a) in audio.enumerated() {
            var s = StreamInfo(index: i + 1, kind: .audio, codecName: a.codec, codecDisplayName: a.codec.uppercased())
            s.language = a.lang
            s.isDefault = i == 0
            s.audio = AudioDetails(sampleRate: 48000, channels: a.channels)
            streams.append(s)
        }
        return MediaInfo(url: URL(fileURLWithPath: "/x.mkv"), formatName: "matroska", containerDisplayName: "MKV", streams: streams)
    }

    func testBadgesLikeTheScreenshot() {
        let name = "Sigma.2026.1080p.NF.WEB-DL.DUAL.DDP5.1.H.264-Spidey.mkv"
        let i = info(video: ("h264", 1920, 1080), audio: [("eac3", 6, "hin"), ("eac3", 6, "tam")])
        XCTAssertEqual(ReleaseBadges.badges(fileName: name, info: i),
                       ["1080p", "DD+ 5.1", "Dual Audio", "H.264", "WEB", "Netflix"])
    }

    func testSourcesAndServices() {
        XCTAssertEqual(ReleaseBadges.source(ReleaseBadges.tokens("Yeh Prem Mol Liya (2026) Hindi HDTC 1080p.mkv")), "HDTC")
        XCTAssertEqual(ReleaseBadges.source(ReleaseBadges.tokens("The.Hunger.Games.2026.1080p.CAM.x264-DKS.mkv")), "CAM")
        XCTAssertEqual(ReleaseBadges.service(ReleaseBadges.tokens("The.Beast.2026.1080p.AMZN.WEB-DL.mkv")), "Prime Video")
        XCTAssertNil(ReleaseBadges.service(ReleaseBadges.tokens("Mad.Max.2015.1080p.BluRay.mkv")))   // "Max" in the name
        XCTAssertEqual(ReleaseBadges.source(ReleaseBadges.tokens("Mad.Max.2015.1080p.BluRay.mkv")), "Blu-ray")
    }

    func testOMDbParsing() throws {
        let ok = Data(#"{"Title":"Inception","Year":"2010","Rated":"PG-13","Runtime":"148 min","Genre":"Action, Sci-Fi","imdbRating":"8.8","imdbVotes":"2,600,000","imdbID":"tt1375666","Response":"True"}"#.utf8)
        let f = try XCTUnwrap(OMDbClient.parse(ok))
        XCTAssertEqual(f.rating, "8.8")
        XCTAssertEqual(f.details, "Action, Sci-Fi · 148 min · PG-13")
        XCTAssertNil(try OMDbClient.parse(Data(#"{"Response":"False","Error":"Movie not found!"}"#.utf8)))
        XCTAssertThrowsError(try OMDbClient.parse(Data(#"{"Response":"False","Error":"Invalid API key!"}"#.utf8)))
        let na = try XCTUnwrap(OMDbClient.parse(Data(#"{"imdbID":"tt1","imdbRating":"N/A","Genre":"Drama","Response":"True"}"#.utf8)))
        XCTAssertNil(na.rating)
    }

    func testOMDbURL() {
        let c = OMDbClient(apiKey: "k")
        XCTAssertEqual(c.url(.init(title: "A Talent For Murder", year: 2026)).absoluteString,
                       "https://www.omdbapi.com/?apikey=k&t=A%20Talent%20For%20Murder&y=2026")
        XCTAssertEqual(c.url(.init(title: "Blade Runner 2099", year: nil, season: 1, episode: 6)).absoluteString,
                       "https://www.omdbapi.com/?apikey=k&t=Blade%20Runner%202099&Season=1&Episode=6")
    }
}
