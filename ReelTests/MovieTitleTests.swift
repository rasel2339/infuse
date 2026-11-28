import XCTest
@testable import Reel

final class MovieTitleTests: XCTestCase {
    private func check(_ file: String, _ title: String, _ subtitle: String? = nil, line: UInt = #line) {
        let t = MovieTitle(fileName: file)
        XCTAssertEqual(t.title, title, file: #filePath, line: line)
        XCTAssertEqual(t.subtitle, subtitle, file: #filePath, line: line)
    }

    func testDottedReleaseNames() {
        check("A.Talent.For.Murder.2026.2160p.AMZN.WEB-DL.DDP5.1.HDR.H.265-CHORTLE.mkv", "A Talent For Murder (2026)")
        check("Sub-Inspector.Yugandhar.2026.1080p.NF.WEB-DL.DDP.5.1.H.264-TeamSyndicate.mkv", "Sub-Inspector Yugandhar (2026)")
        check("Fight.Against.Evil.3.2026.1080p.[Hin-Eng].WEB-DL_World4ufree.Vu.mkv", "Fight Against Evil 3 (2026)")
        check("Con.Air.1997.1080p.BluRay.x265.DD+5.1-Pahe.in.mkv", "Con Air (1997)")
    }

    func testSpacedNamesWithYearInParentheses() {
        check("Gunmaaster G9 (2026) Hindi HDTC 1080p x264 AAC CineVood.mkv", "Gunmaaster G9 (2026)")
        check("The Dark Heaven (2026) (1080p DS4K AMZN WEBRip x265 HEVC 10bit Tamil EAC3 5.1 - ESub) - NazzY.mkv",
              "The Dark Heaven (2026)")
    }

    func testEpisodes() {
        check("Blade.Runner.2099.S01E06.Kill.The.Killers.1080p.AMZN.WEB-DL.DDP5.1.Atmos.H.264-BORGiR.mkv",
              "Blade Runner 2099", "S01E06 · Kill The Killers")
        check("The.Greatest.2026.S01E08.1080p.10bit.WEBRip.6CH.x265.HEVC-PSA.mkv", "The Greatest", "S01E08")
        check("show_name_s2e5_720p.mkv", "show name", "S02E05")
    }

    func testYearAsTheWholeNameStays() {
        check("1917.2019.2160p.UHD.BluRay.x265.mkv", "1917 (2019)")
        check("2012.mkv", "2012")
    }

    func testPlainNamesAreLeftAlone() {
        check("Holiday video.mp4", "Holiday video")
        check("clip.mov", "clip")
    }
}
