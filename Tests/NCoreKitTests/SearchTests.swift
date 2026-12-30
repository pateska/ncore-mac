import XCTest
@testable import NCoreKit

final class SearchTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "nCoreTests.\(UUID().uuidString)"
    override func setUp() { defaults = UserDefaults(suiteName: suite) }
    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    // MARK: Keresőmező

    func testDraftOnlyCountsAfterSubmit() {
        var draft = SearchDraft(), query = Query()
        draft.text = "  dűne "
        draft.field = .leiras
        XCTAssertEqual(query, Query())
        draft.submit(to: &query)
        XCTAssertEqual(query.text, "dűne")
        XCTAssertEqual(query.field, .leiras)

        draft.text = "félig beír"
        draft.field = .imdb
        query.sort = .size
        query.types = ["hd"]
        XCTAssertEqual(query.text, "dűne", "rendezés és kategóriaváltás az elindított keresést viszi tovább")
        XCTAssertTrue(query.url(page: 2).absoluteString.hasSuffix("mire=d%C5%B1ne&miben=leiras"))

        draft.clear(&query)
        XCTAssertEqual(draft.text, "")
        XCTAssertEqual(query.text, "")
        XCTAssertEqual(draft.field, .imdb, "a választó törléskor megmarad")
    }

    func testEmptySubmitDoesNotReload() {
        var draft = SearchDraft(), query = Query()
        draft.field = .cimke
        draft.submit(to: &query)
        XCTAssertEqual(query, Query())
        query.text = "x"
        draft.submit(to: &query)
        XCTAssertEqual(query.text, "")
    }

    func testPrompt() {
        let film = Category.groups[0]
        XCTAssertEqual(Category.searchPrompt(for: Category.all.id), "Keresés mindenhol")
        XCTAssertEqual(Category.searchPrompt(for: film.id), "Keresés itt: Film")
        XCTAssertEqual(Category.searchPrompt(for: "hd_hun"), "Keresés itt: Film, HD magyar")
        XCTAssertEqual(SearchField.allCases.map(\.label), ["Cím", "Leírás", "IMDb", "Címke"])
    }

    // MARK: Kategóriák

    func testVisibleTypes() {
        var c = CategorySettings()
        let film = Category.groups[0], xxx = Category.groups[6]
        XCTAssertEqual(c.searchTypes(for: Category.all.id), ["all_own"])
        XCTAssertEqual(c.searchTypes(for: film.id), film.types)

        xxx.types.forEach { c.setVisible(false, $0) }
        c.setVisible(false, "xvid")
        let all = c.searchTypes(for: Category.all.id)
        XCTAssertEqual(all.count, CategorySettings.allTypes.count - 5)
        XCTAssertFalse(all.contains("xvid") || all.contains("xxx_hd"))
        var q = Query()
        q.types = all
        XCTAssertTrue(q.url(page: 1).absoluteString.contains("tipus=kivalasztottak_kozott&kivalasztott_tipus=hd_hun,hd,"))
        XCTAssertEqual(c.searchTypes(for: film.id), film.types.filter { $0 != "xvid" })
        XCTAssertEqual(c.searchTypes(for: "xvid"), [])
        XCTAssertEqual(c.searchTypes(for: xxx.id), [])
        XCTAssertEqual(c.visibleGroups.map(\.group.name), ["Film", "Sorozat", "Zene", "Játék", "Könyv", "Program"])
        XCTAssertEqual(c.visibleGroups[0].group.id, film.id, "a kijelölés nem vész el, ha egy alkategória rejtett")

        CategorySettings.allTypes.forEach { c.setVisible(false, $0) }
        XCTAssertEqual(c.searchTypes(for: Category.all.id), [])
        CategorySettings.allTypes.forEach { c.setVisible(true, $0) }
        XCTAssertEqual(c.searchTypes(for: Category.all.id), ["all_own"])
    }

    func testImageRuleIsPerType() {
        var c = CategorySettings()
        c.setImage(false, "mp3")
        XCTAssertFalse(c.showsImage("mp3"))
        XCTAssertTrue(c.showsImage("mp3_hun") && c.showsImage("") && c.showsImage("kesobbi_tipus"))
        XCTAssertTrue(c.isVisible("mp3"), "a két kapcsoló független")
        XCTAssertEqual(c.searchTypes(for: Category.all.id), ["all_own"])
    }

    func testSettingsPersistence() {
        XCTAssertEqual(CategorySettings.load(defaults), CategorySettings())
        var c = CategorySettings()
        c.setVisible(false, "xxx_hd")
        c.setImage(false, "ebook")
        c.save(defaults)
        XCTAssertEqual(CategorySettings.load(defaults), c)
        defaults.set(Data("hibás".utf8), forKey: CategorySettings.key)
        XCTAssertEqual(CategorySettings.load(defaults), CategorySettings())
    }

    func testReleaseSearchIsLimitedToVisibleTypes() throws {
        var t = Torrent(id: "1")
        t.title = "Dune.2021.1080p.BluRay-X"
        t.type = "hd"
        t.imdbID = "tt1160419"
        let s = try XCTUnwrap(ReleaseSearch(for: t))
        var c = CategorySettings()
        XCTAssertEqual(s.limited(to: c), s)
        c.setVisible(false, "xvid")
        XCTAssertEqual(Set(s.limited(to: c).query.types), Category.videoTypes.subtracting(["xvid"]))
        Category.videoTypes.forEach { c.setVisible(false, $0) }
        XCTAssertEqual(s.limited(to: c).query.types, [])
    }

    // MARK: TMDB-listák

    private let popular = #"{"page":1,"total_pages":3,"results":[{"id":1,"title":"Dűne: Második rész","original_title":"Dune: Part Two","release_date":"2024-02-27","poster_path":"/p.jpg","vote_average":8.15},{"id":2,"adult":true,"title":"X"},{"id":3,"title":"","original_title":"Új","release_date":"","vote_average":0},{"title":"azonosító nélkül"}]}"#

    func testFilmDecoding() throws {
        let page = try TMDB.parseFilms(Data(popular.utf8), series: false)
        XCTAssertEqual(page.pages, 3)
        XCTAssertEqual(page.films.map(\.id), ["movie:1", "movie:3"])
        XCTAssertEqual(page.films[0].year, 2024)
        XCTAssertEqual(page.films[0].score, 8.15)
        XCTAssertEqual(page.films[1].title, "Új")
        XCTAssertNil(page.films[1].year)
        XCTAssertNil(page.films[1].score)
        let tv = try TMDB.parseFoundFilm(Data(#"{"movie_results":[],"tv_results":[{"id":9,"name":"Sötétség","original_name":"Dark","first_air_date":"2017-12-01"}]}"#.utf8))
        XCTAssertEqual(tv?.id, "tv:9")
        XCTAssertEqual(tv?.originalTitle, "Dark")
        XCTAssertEqual(try TMDB.parseIMDbID(Data(#"{"imdb_id":"tt15239678"}"#.utf8)), "tt15239678")
        XCTAssertNil(try TMDB.parseIMDbID(Data(#"{"imdb_id":null}"#.utf8)))
        XCTAssertNil(try TMDB.parseIMDbID(Data(#"{"imdb_id":""}"#.utf8)))
        XCTAssertEqual(TMDB.popular(page: 2, key: "k").url?.absoluteString, "https://api.themoviedb.org/3/movie/popular?language=hu-HU&page=2&api_key=k")
    }

    func testFilmSearches() throws {
        let film = try TMDB.parseFilms(Data(popular.utf8), series: false).films[0]
        let s = ReleaseSearch.searches(for: film, imdbID: "tt15239678")
        XCTAssertEqual(s.map(\.query.text), ["tt15239678", "Dűne Második rész 2024", "Dune Part Two 2024"])
        XCTAssertEqual(s.map(\.query.field), [.imdb, .name, .name])
        XCTAssertEqual(ReleaseSearch.searches(for: film, imdbID: nil).count, 2)

        func torrent(_ title: String, imdb: String? = nil) -> Torrent {
            var t = Torrent(id: "1")
            t.title = title
            t.type = "hd"
            t.imdbID = imdb
            t.derive()
            return t
        }
        XCTAssertTrue(s[2].matches(torrent("Dune.Part.Two.2024.1080p.BluRay.x264-GRP")))
        XCTAssertFalse(s[2].matches(torrent("Dune.Part.Two.2024.1080p.BluRay.x264-GRP", imdb: "tt0000001")))
        XCTAssertFalse(s[2].matches(torrent("Making.of.Dune.Part.Two.2024.1080p.WEB.x264-GRP")), "azonos év, más cím")
        XCTAssertFalse(s[2].matches(torrent("Dune.Part.Two.1984.1080p.BluRay.x264-GRP")))

        let foreign = TMDB.Film(number: 5, series: false, title: "Szellemirtók", originalTitle: "千と千尋", year: 2001)
        XCTAssertEqual(ReleaseSearch.searches(for: foreign, imdbID: nil).map(\.query.text), ["Szellemirtók 2001"])
        let tv = TMDB.Film(number: 9, series: true, title: "Dark", originalTitle: "Dark", year: 2017)
        XCTAssertEqual(ReleaseSearch.searches(for: tv, imdbID: nil).map(\.query.text), ["Dark"], "sorozatnál az évadok éve eltér")
    }

    func testListsAreCachedAndFallBack() async throws {
        actor Log { var paths: [String] = []; func add(_ p: String) { paths.append(p) } }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let log = Log(), body = popular
        let transport: TMDBClient.Transport = { r in
            let path = r.url!.path
            await log.add(path)
            if path.contains("/find/") { return (Data(#"{"movie_results":[{"id":1,"title":"A"}]}"#.utf8), 200) }
            if path.hasSuffix("recommendations") { return (Data(#"{"results":[]}"#.utf8), 200) }
            return (Data(body.utf8), 200)
        }
        let file = dir.appendingPathComponent("tmdb.json")
        let client = TMDBClient(file: file, transport: transport)
        do { _ = try await client.popular(page: 1); XCTFail() } catch { XCTAssertEqual(error as? TMDBError, .noKey) }
        await client.setKey("k")
        _ = try await client.popular(page: 1)
        let second = TMDBClient(file: file, transport: transport)
        await second.setKey("k")
        _ = try await second.popular(page: 1)
        var paths = await log.paths
        XCTAssertEqual(paths, ["/3/movie/popular"], "újraindítás után is a tárolt lista jön")
        _ = try await second.popular(page: 1, fresh: true)
        let similar = try await second.similar(imdbID: "tt1")
        XCTAssertEqual(similar.map(\.id), ["movie:3"], "a kiinduló film nem szerepel")
        paths = await log.paths
        XCTAssertEqual(paths.suffix(3), ["/3/find/tt1", "/3/movie/1/recommendations", "/3/movie/1/similar"])
    }
}
