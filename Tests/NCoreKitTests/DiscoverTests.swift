import XCTest
@testable import NCoreKit

final class DiscoverTests: XCTestCase {
    private let today = Day("2026-12-31")!
    private func query(_ r: DiscoverRequest, page: Int = 1) -> (String, [String: String]) {
        let u = TMDB.discover(r, page: page, today: today, key: "k").url!
        return (u.path, Dictionary(uniqueKeysWithValues: URLComponents(url: u, resolvingAgainstBaseURL: false)!.queryItems!.filter { $0.name != "api_key" }.map { ($0.name, $0.value ?? "") }))
    }

    func testFilmFilter() {
        var f = DiscoverFilter()
        (f.country, f.language, f.genres, f.fromYear, f.toYear, f.minimumScore, f.runtime, f.sort) = ("HU", "hu", [35, 18], 2010, 2020, 7, .medium, .score)
        f.seriesGenres = [10765]
        let (path, q) = query(.filter(f), page: 3)
        XCTAssertEqual(path, "/3/discover/movie")
        XCTAssertEqual(q, ["language": "hu-HU", "include_adult": "false", "with_origin_country": "HU", "with_original_language": "hu", "with_genres": "18,35",
                           "primary_release_date.gte": "2010-01-01", "primary_release_date.lte": "2020-12-31", "vote_average.gte": "7", "vote_count.gte": "200",
                           "with_runtime.gte": "90", "with_runtime.lte": "120", "sort_by": "vote_average.desc", "page": "3"])
    }

    func testSeriesUsesOwnNames() {
        var f = DiscoverFilter()
        (f.series, f.sort, f.runtime, f.fromYear) = (true, .release, .long, 2024)
        f.filmGenres = [18]
        let (path, q) = query(.filter(f))
        XCTAssertEqual(path, "/3/discover/tv")
        XCTAssertEqual(q["sort_by"], "first_air_date.desc")
        XCTAssertEqual(q["first_air_date.gte"], "2024-01-01")
        XCTAssertEqual(q["first_air_date.lte"], "2026-12-31", "a megjelenés szerinti lista a mai nappal kezdődik")
        XCTAssertEqual(q["with_runtime.gte"], "60")
        for k in ["with_runtime.lte", "with_genres", "vote_count.gte", "primary_release_date.gte"] { XCTAssertNil(q[k], k) }
    }

    func testYearsAndReset() {
        var f = DiscoverFilter()
        (f.fromYear, f.toYear) = (2020, 2010)
        XCTAssertEqual(query(.filter(f)).1["primary_release_date.gte"], "2010-01-01")
        XCTAssertEqual(query(.filter(f)).1["primary_release_date.lte"], "2020-12-31")
        (f.fromYear, f.toYear, f.sort) = (2027, nil, .release)
        XCTAssertNil(query(.filter(f)).1["primary_release_date.lte"], "jövőbeli évet kifejezetten kért")
        f.series = true
        XCTAssertFalse(f.isDefault)
        XCTAssertTrue(f.cleared.isDefault)
        XCTAssertTrue(f.cleared.series)
        XCTAssertEqual(try JSONDecoder().decode(DiscoverFilter.self, from: JSONEncoder().encode(f)), f)
    }

    func testTitleIgnoresFilters() {
        var f = DiscoverFilter()
        (f.country, f.series) = ("HU", true)
        let (path, q) = query(DiscoverRequest(text: "  Minta & Társa ", filter: f))
        XCTAssertEqual(path, "/3/search/tv")
        XCTAssertEqual(q, ["query": "Minta & Társa", "language": "hu-HU", "include_adult": "false", "page": "1"])
        XCTAssertEqual(DiscoverRequest(text: " ", filter: f), .filter(f))
    }

    func testGenresAndNames() throws {
        let g = try TMDB.parseGenres(Data(#"{"genres":[{"id":10765,"name":"Sci-Fi & Fantasy"},{"id":18,"name":"dráma"},{"id":10762,"name":""},{"id":1,"name":null}]}"#.utf8))
        XCTAssertEqual(g.map(\.name), ["Dráma", "Gyerek", "Sci-fi és fantasy"])
        XCTAssertEqual(HungarianNames.countries.first { $0.id == "HU" }?.name, "Magyarország")
        XCTAssertEqual(HungarianNames.languages.first { $0.id == "hu" }?.name, "Magyar")
        XCTAssertEqual(HungarianNames.commonCountries.count, 9)
        XCTAssertEqual(HungarianNames.commonLanguages.count, 8)
    }

    // MARK: SubDL címkereső

    func testSubtitleTitles() throws {
        let t = try SubDL.parseTitles(Data(#"{"results":[{"sd_id":"sd12","type":"tv","name":"Minta","original_name":"Sample","year":2020,"imdb_id":"tt0000005","subtitles_count":4},{"sd_id":13,"type":"movie","name":"Minta","imdb_id":"rossz"},{"type":"movie","name":"azonosító nélkül"}]}"#.utf8))
        XCTAssertEqual(t, [SubtitleTitle(id: "sd12", imdbID: "tt0000005", name: "Minta", originalName: "Sample", year: 2020, series: true, count: 4),
                           SubtitleTitle(id: "13", imdbID: nil, name: "Minta", originalName: nil, year: nil, series: false, count: nil)])
        XCTAssertThrowsError(try SubDL.parseTitles(Data("{}".utf8)))
        let r = SubDL.titles("A+B & C", series: true, key: "titok")
        XCTAssertEqual(r.url?.query, "q=A%2BB%20%26%20C&limit=30&type=tv")
        XCTAssertFalse(r.url!.absoluteString.contains("titok"))
    }

    func testSubtitleQueryWithoutTorrent() throws {
        let series = SubtitleTitle(id: "sd12", imdbID: nil, name: "Minta", originalName: nil, year: nil, series: true, count: nil)
        let q = SubtitleQuery(series, season: 2, episode: 3, languages: [.german])
        let url = SubDL.search(q, .german, q.attempts.first ?? [], key: "k").url!.query!
        for part in ["sd_id=sd12", "type=tv", "languages=DE", "season=2", "episode=3"] { XCTAssertTrue(url.contains(part), "\(part): \(url)") }
        XCTAssertNil(SubtitleQuery(series, season: nil, episode: 3, languages: [.german]).episodes, "évad nélkül a résznek nincs értelme")
        let found = try SubDL.parseSearch(Data(#"{"subtitles":[{"release_name":"Minta.S02E03.WEB-X","n_id":"n1","language":"DE","url":"/subtitle/n1.zip","season":2,"episode":3}]}"#.utf8), q, .german)
        XCTAssertEqual(found.map(\.name), ["Minta.S02E03.WEB-X"])
        XCTAssertLessThan(found[0].score, SubtitleMatch.good, "nincs mihez hasonlítani")
    }
}
