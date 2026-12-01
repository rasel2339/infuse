import XCTest
import CoreVideo
@testable import Reel

final class PlayerExtrasTests: XCTestCase {
    // MARK: Next episode

    func testNextEpisodeInSeasonThenNextSeason() {
        let dir = URL(fileURLWithPath: "/tmp/show")
        func f(_ n: String) -> URL { dir.appendingPathComponent(n) }
        let files = [f("Blade.Runner.2099.S01E05.1080p.mkv"), f("Blade.Runner.2099.S01E07.Name.1080p.mkv"),
                     f("Blade.Runner.2099.S01E06.Kill.The.Killers.1080p.mkv"), f("Blade.Runner.2099.S02E01.mkv"),
                     f("Other.Show.S01E07.mkv"), f("notes.txt")]
        XCTAssertEqual(Episodes.next(after: files[0], in: files)?.lastPathComponent, "Blade.Runner.2099.S01E06.Kill.The.Killers.1080p.mkv")
        XCTAssertEqual(Episodes.next(after: files[1], in: files)?.lastPathComponent, "Blade.Runner.2099.S02E01.mkv")
        XCTAssertNil(Episodes.next(after: files[3], in: files))
        XCTAssertNil(Episodes.next(after: f("Sigma.2026.1080p.mkv"), in: files))   // a film
    }

    func testIntroMarks() {
        let show = "Test Show \(UUID())"
        XCTAssertNil(Episodes.intro(series: show))
        Episodes.setIntro(series: show, start: 30, end: nil)
        XCTAssertNil(Episodes.intro(series: show))            // end not marked yet
        Episodes.setIntro(series: show, start: nil, end: 95)
        XCTAssertEqual(Episodes.intro(series: show), 30...95)
        Episodes.clearIntro(series: show)
        XCTAssertNil(Episodes.intro(series: show))
    }

    // MARK: Languages

    private func audio(_ i: Int, _ lang: String?, channels: Int = 6, isDefault: Bool = false) -> StreamInfo {
        var s = StreamInfo(index: i, kind: .audio, codecName: "eac3", codecDisplayName: "E-AC-3")
        s.language = lang
        s.isDefault = isDefault
        s.audio = AudioDetails(sampleRate: 48000, channels: channels)
        return s
    }

    private func sub(_ id: String, _ lang: String?, forced: Bool = false, sdh: Bool = false) -> SubtitleTrack {
        SubtitleTrack(id: id, source: .embedded(streamIndex: 0), language: lang, title: nil, format: "SRT",
                      isForced: forced, isDefault: false, isHearingImpaired: sdh, isBitmap: false)
    }

    func testPreferredAudioLanguage() {
        let streams = [audio(1, "tam", isDefault: true), audio(2, "hin", channels: 2), audio(3, "hi", channels: 6)]
        var p = LanguagePreferences(audioLanguage: LanguagePreferences.normalize("hi"))
        XCTAssertEqual(p.audio(in: streams)?.index, 3)        // Hindi, most channels
        p.audioLanguage = "eng"
        XCTAssertNil(p.audio(in: streams))                    // keep the file's default
        XCTAssertEqual(LanguagePreferences.normalize("ger"), "deu")
        XCTAssertNil(LanguagePreferences.normalize("und"))
    }

    func testSubtitleModes() {
        let tracks = [sub("en-sdh", "eng", sdh: true), sub("en", "en"), sub("forced", "hin", forced: true), sub("bn", "ben")]
        var p = LanguagePreferences(subtitleMode: .whenForeign, subtitleLanguage: "eng")
        XCTAssertEqual(p.subtitle(tracks, audioLanguage: "hin", fallback: nil)?.id, "en")       // foreign → English, not SDH
        XCTAssertNil(p.subtitle(tracks, audioLanguage: "eng", fallback: tracks[3]))            // English film → none
        p.subtitleMode = .off
        XCTAssertEqual(p.subtitle(tracks, audioLanguage: "hin", fallback: tracks[1])?.id, "forced")
        p.subtitleMode = .always
        p.subtitleLanguage = "ben"
        XCTAssertEqual(p.subtitle(tracks, audioLanguage: "ben", fallback: nil)?.id, "bn")
        p.subtitleMode = .automatic
        XCTAssertEqual(p.subtitle(tracks, audioLanguage: "hin", fallback: tracks[0])?.id, "en-sdh")
    }

    // MARK: Sound boost

    func testLouderDoublesQuietSoundAndNeverClips() {
        let e = AudioEnhancer(mode: .louder)
        let quiet = [Float](repeating: 0.1, count: 2000)
        let out = e.process(quiet, speakers: [.frontLeft, .frontRight], sampleRate: 48000)
        XCTAssertEqual(out[1999], 0.2, accuracy: 0.001)
        let loud = (0..<48000).map { Float(sin(Double($0) * 0.05)) * 0.9 }
        let limited = e.process(loud, speakers: [.frontLeft, .frontRight], sampleRate: 48000)
        XCTAssertLessThanOrEqual(limited.map(abs).max()!, 0.9)
    }

    func testDialogueRaisesTheCentre() {
        let e = AudioEnhancer(mode: .dialogue)
        let speakers: [Speaker] = [.frontLeft, .frontRight, .center, .lfe, .surroundLeft, .surroundRight]
        let frame: [Float] = [0.1, 0.1, 0.1, 0.1, 0.1, 0.1]
        let out = e.process(frame, speakers: speakers, sampleRate: 48000)
        XCTAssertEqual(out[2], 0.2, accuracy: 0.001)
        XCTAssertEqual(out[0], 0.08, accuracy: 0.001)
    }

    func testNightModeNarrowsTheRange() {
        let e = AudioEnhancer(mode: .night)
        let quiet = [Float](repeating: 0.01, count: 48000 * 2)
        let q = e.process(quiet, speakers: [.frontLeft, .frontRight], sampleRate: 48000).last!
        e.reset()
        let loud = [Float](repeating: 0.8, count: 48000 * 2)
        let l = e.process(loud, speakers: [.frontLeft, .frontRight], sampleRate: 48000).last!
        XCTAssertGreaterThan(q, 0.02)            // quiet parts come up
        XCTAssertLessThan(l / q, 0.8 / 0.01 / 4) // the gap shrinks a lot
    }

    // MARK: Titles

    func testLibraryShowsCleanTitles() {
        let id = FileIdentity(url: URL(fileURLWithPath: "/tmp/x.mkv"))
        let movie = MediaItem(identity: id, url: URL(fileURLWithPath: "/v/Sigma.2026.1080p.NF.WEB-DL.DUAL.DDP5.1.H.264-Spidey.mkv"),
                              folderID: nil, fileSize: 1, modified: Date(), info: nil)
        XCTAssertEqual(movie.title, "Sigma (2026)")
        XCTAssertFalse(movie.isEpisode)
        let ep = MediaItem(identity: id, url: URL(fileURLWithPath: "/v/Blade.Runner.2099.S01E06.Kill.The.Killers.1080p.mkv"),
                           folderID: nil, fileSize: 1, modified: Date(), info: nil)
        XCTAssertEqual(ep.title, "Blade Runner 2099 · S01E06 · Kill The Killers")
        XCTAssertTrue(ep.isEpisode)
        let groups = SeriesGroup.groups([movie, ep])
        XCTAssertEqual(groups.map(\.name), ["Blade Runner 2099"])
        XCTAssertEqual(groups[0].seasons.map(\.season), [1])
    }

    func testOMDbSeriesURL() {
        XCTAssertEqual(OMDbClient(apiKey: "k").url(.init(title: "Blade Runner 2099", series: true)).absoluteString,
                       "https://www.omdbapi.com/?apikey=k&t=Blade%20Runner%202099&type=series")
    }
}

/// Uses a real video when one is available (skipped otherwise).
final class FrameGrabberTests: XCTestCase {
    func testThumbnailAndScreenshot() async throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("TestMedia/h264_aac.mp4")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: url.path))
        let file = try MediaFile(url: url)
        let v = try XCTUnwrap(file.info.primaryVideo)
        let grabber = FrameGrabber(url: url, streamIndex: v.index, details: try XCTUnwrap(v.video))
        let thumb = await grabber.thumbnail(at: 1, width: 224)
        XCTAssertEqual(thumb?.width, 224)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("shots-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let shot = try await grabber.screenshot(at: 1.5, name: "Test", folder: dir)
        XCTAssertEqual(shot.pathExtension, "png")
        XCTAssertGreaterThan((try FileManager.default.attributesOfItem(atPath: shot.path)[.size] as? Int) ?? 0, 1000)
    }
}
