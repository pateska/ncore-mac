import XCTest
@testable import NCoreKit
@testable import nCoreApp

final class ReleasePageTests: XCTestCase {
    private let film = TMDB.Film(number: 5, series: false, title: "Kitalált film", originalTitle: "", year: 2027)

    func testFilmPageShowsInfoAndSearchesAtOnce() {
        for f in [film, TMDB.Film(number: 5, series: true, title: "Kitalált sorozat", originalTitle: "", year: nil)] {
            let page = ReleasePage(source: .film(f))
            XCTAssertEqual(page.film, f)
            XCTAssertNil(page.release)
            XCTAssertTrue(page.searchesOnOpen)
        }
    }

    func testUpcomingPageWaitsForTheButton() throws {
        let day = Day(2027, 1, 5), release = TMDB.Release(day: day, kind: .digital, region: "HU")
        let details = TMDB.Details(film: film, overview: nil, language: nil, trailer: nil, otherVideos: false, releases: [release], firstAnywhere: day, premiere: day)
        let page = ReleasePage(source: .upcoming(try XCTUnwrap(Upcoming(details, today: Day(2026, 12, 31)))))
        XCTAssertEqual(page.film, film)
        XCTAssertEqual(page.release, release)
        XCTAssertFalse(page.searchesOnOpen)
        // A két lap külön nyílik, de a már megtalált kiadások közösek.
        let other = ReleasePage(source: .film(film))
        XCTAssertEqual(page.releasesID, other.releasesID)
        XCTAssertNotEqual(page.id, other.id)
    }

    func testTorrentTileHasNoFilmInfo() throws {
        let tile = try XCTUnwrap(Grouping.tiles([.init(id: "1", title: "Kitalalt.2027.1080p-X", type: "hd_hun")]).first)
        let page = ReleasePage(source: .tile(tile))
        XCTAssertNil(page.film)
        XCTAssertTrue(page.searchesOnOpen)
    }
}
