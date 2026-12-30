import XCTest
@testable import NCoreKit

final class UpcomingTests: XCTestCase {
    private let today = Day(2026, 12, 30)
    private func film(_ n: Int, _ title: String = "F") -> TMDB.Film { .init(number: n, series: false, title: title, originalTitle: "", year: 2026) }
    private func release(_ day: Day, _ region: String = "HU", _ kind: TMDB.Release.Kind = .digital) -> TMDB.Release { .init(day: day, kind: kind, region: region) }
    private func upcoming(_ n: Int, _ day: Day, _ title: String = "F") -> Upcoming {
        Upcoming(.init(film: film(n, title), otherVideos: false, releases: [release(day)], firstAnywhere: day), today: today)!
    }

    // MARK: Nap

    func testDayIgnoresTimeZones() {
        XCTAssertEqual(Day("2027-01-05T00:00:00.000Z"), Day(2027, 1, 5))
        XCTAssertEqual(Day("2028-02-29"), Day(2028, 2, 29))
        for bad in ["", "2027", "2027-13-01", "2027-02-29", "2027-04-31", "2027-00-10", "x-y-z"] { XCTAssertNil(Day(bad), bad) }
        // 23:30 UTC: Budapesten már másnap van, New Yorkban még nem.
        let late = Date(timeIntervalSince1970: 1_798_673_400)
        XCTAssertEqual(Day(late, in: TimeZone(identifier: "Europe/Budapest")!), Day(2026, 12, 31))
        XCTAssertEqual(Day(late, in: TimeZone(identifier: "America/New_York")!), Day(2026, 12, 30))
        XCTAssertEqual(Day(2027, 1, 5).long, "2027. január 5.")
    }

    func testMonths() {
        XCTAssertEqual(today.month(0), Day(2026, 12, 1)...Day(2026, 12, 31))
        XCTAssertEqual(today.month(2), Day(2027, 2, 1)...Day(2027, 2, 28))
        XCTAssertEqual(today.month(13), Day(2028, 1, 1)...Day(2028, 1, 31))
    }

    // MARK: Dátum

    /// `earlier` a más országokban ismert első megjelenés.
    private func choose(_ releases: [TMDB.Release], earlier: Day? = nil, premiere: Day? = Day(2026, 9, 1)) -> TMDB.Release? {
        TMDB.Details(film: film(1), otherVideos: false, releases: releases,
                     firstAnywhere: (releases.map(\.day) + [earlier].compactMap { $0 }).min(), premiere: premiere).upcoming(today: today)
    }

    func testReleaseChoice() {
        let hu = release(Day(2027, 3, 1)), us = release(Day(2027, 1, 2), "US")
        XCTAssertEqual(choose([us, hu]), hu, "a magyar akkor is nyer, ha későbbi")
        XCTAssertEqual(choose([us]), us)
        XCTAssertEqual(choose([release(today)])?.day, today, "a mai még számít")
        XCTAssertNil(choose([release(Day(2026, 12, 29))]))
        XCTAssertNil(choose([release(Day(2027, 1, 1), "DE")]))
        let disc = release(Day(2027, 2, 1), "HU", .physical)
        XCTAssertEqual(choose([hu, disc]), disc, "a korábbi")
        XCTAssertEqual(choose([release(hu.day, "HU", .physical), hu]), hu, "azonos napon a digitális")
    }

    /// A 0.7 hibája: régi filmek új dátumai is közelgőnek számítottak. Valódi TMDB-adatok.
    func testOldFilmsWithNewDatesAreLeftOut() {
        let equalizer = [release(Day(2023, 10, 3), "US"), release(Day(2023, 11, 14), "US", .physical), release(Day(2027, 1, 1), "US")]
        XCTAssertNil(choose(equalizer, premiere: Day(2023, 8, 30)))
        XCTAssertNil(choose([release(Day(2027, 2, 23), "US", .physical)], premiere: Day(1998, 1, 1)), "hiányzó korábbi dátumnál a bemutató dönt")
        let hu = release(Day(2027, 1, 20)), us = release(Day(2027, 1, 20), "US")
        XCTAssertNil(choose([us], earlier: Day(2026, 12, 1)), "máshol már megjelent")
        XCTAssertEqual(choose([us], earlier: Day(2027, 1, 5)), us, "máshol is csak ezután")
        XCTAssertEqual(choose([hu], earlier: Day(2026, 7, 1)), hu, "az első magyar megjelenés fél évig még érdekes")
        XCTAssertNil(choose([hu], earlier: Day(2026, 6, 29)))
        XCTAssertNil(choose([release(Day(2026, 11, 1)), us]), "itthon már kijött, az amerikai sem kell")
        XCTAssertEqual(choose([us], premiere: Day(2025, 7, 20)), us, "18 hónap még belefér")
        XCTAssertNil(choose([us], premiere: Day(2025, 7, 19)))
        XCTAssertEqual(Day(2027, 8, 31).minus(months: 18), Day(2026, 2, 28))
    }

    // MARK: Részletek

    private let json = #"""
    {"id":5,"title":"Magyar cím","original_title":"원제","original_language":"ko","release_date":"2025-12-01","overview":"  ","poster_path":"/p.jpg",
     "videos":{"results":[{"iso_639_1":"en","key":"aaaaaaaaaaa","site":"YouTube","type":"Trailer","official":true}]},
     "translations":{"translations":[{"iso_639_1":"en","data":{"overview":"English"}},{"iso_639_1":"ko","data":{"overview":"한국어"}}]},
     "release_dates":{"results":[
       {"iso_3166_1":"HU","release_dates":[{"release_date":"2027-01-01T00:00:00.000Z","type":3},{"release_date":"2026-12-31T00:00:00.000Z","type":1}]},
       {"iso_3166_1":"US","release_dates":[{"release_date":"2027-01-15T00:00:00.000Z","type":5},{"release_date":"2027-01-08T00:00:00.000Z","type":4},{"release_date":"2027-01-02T00:00:00.000Z","type":6}]},
       {"iso_3166_1":"DE","release_dates":[{"release_date":"2027-01-01T00:00:00.000Z","type":4}]}]}}
    """#

    func testDetails() throws {
        let d = try TMDB.parseDetails(Data(json.utf8), of: film(5))
        XCTAssertEqual(d.film.year, 2025, "a film éve az elsődleges bemutatóé, nem a digitális megjelenésé")
        XCTAssertEqual(d.film.title, "Magyar cím")
        XCTAssertEqual(d.overview, "한국어", "magyar híján az eredeti")
        XCTAssertEqual(d.releases.count, 2, "mozis, tévés és más országbeli dátum nem marad benne")
        XCTAssertEqual(d.firstAnywhere, Day(2027, 1, 1), "a német dátum is számít, a mozis nem")
        XCTAssertEqual(d.premiere, Day(2025, 12, 1))
        let u = Upcoming(d, today: today)
        XCTAssertEqual(u?.release, release(Day(2027, 1, 8), "US"))
        XCTAssertEqual(u?.release.isAmerican, true)
        let hungarian = try TMDB.parseDetails(Data(json.replacingOccurrences(of: #""overview":"  ""#, with: #""overview":"Magyar""#).utf8), of: film(5))
        XCTAssertEqual(hungarian.overview, "Magyar")
        XCTAssertNil(try TMDB.parseDetails(Data(#"{"id":5,"title":"A"}"#.utf8), of: film(5)).overview)
    }

    func testRequests() {
        XCTAssertEqual(TMDB.discover(Day(2027, 1, 1)...Day(2027, 1, 31), region: "HU", page: 2, key: "k").url?.absoluteString,
                       "https://api.themoviedb.org/3/discover/movie?language=hu-HU&region=HU&with_release_type=4%7C5&release_date.gte=2027-01-01&release_date.lte=2027-01-31&primary_release_date.gte=2025-07-01&sort_by=popularity.desc&include_adult=false&page=2&api_key=k")
        var ko = film(5)
        ko.language = "ko"
        XCTAssertTrue(TMDB.details(ko, key: "k").url!.absoluteString.contains("include_video_language=en,hu,ko"))
    }

    // MARK: Előzetes

    private func video(_ language: String, _ type: String, _ key: String, official: Bool = false, site: String = "YouTube") -> TMDB.Video {
        .init(iso_639_1: language, key: String(repeating: key, count: 11), site: site, type: type, official: official)
    }

    func testTrailerChoice() {
        func pick(_ v: [TMDB.Video]) -> String? { TMDB.trailer(v, original: "ko")?.absoluteString.last.map(String.init) }
        let hu = video("hu", "Teaser", "h"), ko = video("ko", "Trailer", "k", official: true), en = video("en", "Trailer", "e", official: true)
        XCTAssertEqual(pick([en, ko, hu]), "h", "a nyelv az első szempont")
        XCTAssertEqual(pick([en, ko]), "k")
        XCTAssertEqual(pick([video("en", "Teaser", "t", official: true), video("en", "Trailer", "r"), en]), "e")
        XCTAssertEqual(pick([video("en", "Teaser", "t", official: true), video("en", "Trailer", "r")]), "r", "a típus előbbre való a hivatalosnál")
        XCTAssertNil(pick([video("de", "Trailer", "d"), video("en", "Clip", "c")]))
    }

    func testTrailerKeysAreValidated() {
        func url(_ key: String, _ site: String) -> String? {
            TMDB.trailer([.init(iso_639_1: "en", key: key, site: site, type: "Trailer")], original: nil)?.absoluteString
        }
        XCTAssertEqual(url("abc-_123XYZ", "YouTube"), "https://www.youtube.com/watch?v=abc-_123XYZ")
        XCTAssertEqual(url("76979871", "Vimeo"), "https://vimeo.com/76979871")
        for (key, site) in [("short", "YouTube"), ("abc-_123XYZ&x=1", "YouTube"), ("abc-_123XY/", "YouTube"), ("abc-_123XYZ\n", "YouTube"),
                            ("../evil", "Vimeo"), ("12\n", "Vimeo"), ("abc-_123XYZ", "Dailymotion")] { XCTAssertNil(url(key, site), key) }
    }

    // MARK: Lista

    func testListOrderSectionsAndDuplicates() {
        var list = UpcomingList(today: today)
        XCTAssertEqual(list.next, today...Day(2026, 12, 31), "a tegnapi nap nem kell")
        // A 3-as februári dátuma csak a saját hónapjával jelenhet meg.
        list.add([upcoming(2, Day(2026, 12, 31)), upcoming(1, today), upcoming(3, Day(2027, 2, 1))])
        XCTAssertEqual(list.months.map(\.title), ["2026. december"])
        XCTAssertEqual(list.months[0].films.map(\.film.number), [1, 2])
        XCTAssertEqual(list.next, Day(2027, 1, 1)...Day(2027, 1, 31))
        list.add([upcoming(5, Day(2027, 1, 9), "Zebra"), upcoming(4, Day(2027, 1, 9), "Állat"), upcoming(2, Day(2026, 12, 31))])
        let before = list.months.flatMap(\.films).map(\.id)
        list.add([upcoming(3, Day(2027, 2, 1)), upcoming(6, Day(2027, 2, 28))])
        let all = list.months.flatMap(\.films)
        XCTAssertEqual(all.map(\.film.number), [1, 2, 4, 5, 3, 6])
        XCTAssertEqual(Array(all.map(\.id).prefix(before.count)), before, "a már látható rész nem rendeződik át")
        XCTAssertEqual(list.months.map(\.films.count), [2, 2, 2])
    }

    func testListLimits() {
        var list = UpcomingList(today: today), n = 0
        while let days = list.next { n += 1; list.add([upcoming(n, days.upperBound)]) }
        XCTAssertEqual(n, 7)
        XCTAssertEqual(list.months.last?.title, "2027. június")
        var big = UpcomingList(today: today)
        big.add((0..<200).map { upcoming($0, today) })
        XCTAssertNil(big.next)
    }

    // MARK: Kérések

    private actor Log {
        var urls: [URL] = [], running = 0, most = 0
        func start(_ u: URL) { urls.append(u); running += 1; most = max(most, running) }
        func stop() { running -= 1 }
        func clear() { urls = [] }
    }

    func testUpcomingRequests() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let log = Log(), json = json
        let transport: TMDBClient.Transport = { r in
            let u = r.url!
            await log.start(u)
            try await Task.sleep(for: .milliseconds(5))
            await log.stop()
            if u.path.hasSuffix("discover/movie") {
                let hu = u.query!.contains("region=HU")
                let ids = hu ? [1, 2] : Array(2...9)
                return (Data("{\"total_pages\":1,\"results\":[\(ids.map { "{\"id\":\($0),\"title\":\"T\"}" }.joined(separator: ","))]}".utf8), 200)
            }
            if u.path.hasSuffix("/9") { return (Data(#"{"success":false}"#.utf8), 404) }
            return (Data(json.replacingOccurrences(of: #""id":5"#, with: "\"id\":\(u.lastPathComponent)").utf8), 200)
        }
        let client = TMDBClient(file: dir.appendingPathComponent("tmdb.json"), transport: transport)
        await client.setKey("k")
        let days = Day(2027, 1, 1)...Day(2027, 1, 31)
        let films = try await client.upcoming(days, today: today)
        XCTAssertEqual(Set(films.map(\.film.number)), Set(1...8), "minden film egyszer; a törölt kimarad")
        XCTAssertEqual(films.count, 8)
        let most = await log.most
        XCTAssertEqual(most, 3)
        await log.clear()
        _ = try await client.details(of: films[0].film)
        let second = TMDBClient(file: dir.appendingPathComponent("tmdb.json"), transport: transport)
        await second.setKey("k")
        _ = try await second.upcoming(days, today: today)
        let again = await log.urls.map(\.lastPathComponent)
        XCTAssertEqual(again, ["9"], "néhány óráig minden a tárból jön, újraindítás után is")
    }

    /// A Népszerű most, a hasonló és a mentett filmek lapja ugyanazt a tárolt választ használja, mint a Hamarosan.
    func testFilmPageDetailsAreShared() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let log = Log()
        let client = TMDBClient(file: dir.appendingPathComponent("tmdb.json")) { r in
            let u = r.url!
            await log.start(u)
            if u.path.hasSuffix("popular") { return (Data(#"{"total_pages":1,"results":[{"id":1,"title":"A"},{"id":2,"title":"B"}]}"#.utf8), 200) }
            if u.path.hasSuffix("tv/7") {
                return (Data(#"{"id":7,"name":"S","overview":"","original_language":"en","videos":{"results":[{"iso_639_1":"en","key":"aaaaaaaaaaa","site":"YouTube","type":"Trailer"}]},"translations":{"translations":[{"iso_639_1":"en","data":{"overview":"English"}}]}}"#.utf8), 200)
            }
            return (Data(#"{"id":1,"title":"A","overview":"Leírás","original_language":"en","videos":{"results":[{"iso_639_1":"en","key":"aaaaaaaaaaa","site":"YouTube","type":"Trailer"}]}}"#.utf8), 200)
        }
        await client.setKey("k")
        let film = try await client.popular(page: 1).films[0]
        var paths = await log.urls.map(\.path)
        XCTAssertEqual(paths, ["/3/movie/popular"], "a rácshoz nem kér előre leírást")
        let text = try await client.details(of: film).overview, trailer = try await client.trailer(of: film)
        XCTAssertEqual(text, "Leírás")
        XCTAssertNotNil(trailer)
        _ = try await client.details(of: film)
        paths = await log.urls.map(\.path)
        XCTAssertEqual(paths, ["/3/movie/popular", "/3/movie/1"], "a leírás, az előzetes és az újranyitás egyetlen kérés")
        // Sorozatnál is van leírás, magyar híján angolul.
        let series = TMDB.Film(number: 7, series: true, title: "S", originalTitle: "", year: nil)
        let english = try await client.details(of: series).overview, second = try await client.trailer(of: series)
        XCTAssertEqual(english, "English")
        XCTAssertNotNil(second)
    }

    func testTrailerSharesTheLookup() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let log = Log()
        let transport: TMDBClient.Transport = { r in
            let u = r.url!
            await log.start(u)
            if u.path.contains("/find/") {
                let series = u.path.hasSuffix("tt2")
                return (Data("{\"\(series ? "tv" : "movie")_results\":[{\"id\":\(series ? 2 : 1),\"title\":\"A\",\"overview\":\"L\",\"poster_path\":\"/p\",\"original_language\":\"en\"}]}".utf8), 200)
            }
            if u.path.hasSuffix("videos") { return (Data(#"{"results":[{"iso_639_1":"en","key":"aaaaaaaaaaa","site":"YouTube","type":"Trailer"}]}"#.utf8), 200) }
            return (Data(#"{"id":1,"title":"A","original_language":"en","videos":{"results":[]}}"#.utf8), 200)
        }
        let client = TMDBClient(file: dir.appendingPathComponent("tmdb.json"), transport: transport)
        await client.setKey("k")
        async let info = client.info(imdbID: "tt1"), url = client.trailer(imdbID: "tt1")
        let (text, trailer) = try await (info.overview, url)
        XCTAssertEqual(text, "L")
        XCTAssertEqual(trailer?.absoluteString, "https://www.youtube.com/watch?v=aaaaaaaaaaa")
        var paths = await log.urls.map(\.path)
        XCTAssertEqual(paths, ["/3/find/tt1", "/3/movie/1", "/3/movie/1/videos"], "a film megkeresése közös, csak a hiányzó nyelvet kéri külön")
        await log.clear()
        let none = try await client.trailer(imdbID: "tt2")
        XCTAssertNil(none)
        paths = await log.urls.map(\.path)
        XCTAssertEqual(paths, ["/3/find/tt2", "/3/tv/2"])
    }
}
