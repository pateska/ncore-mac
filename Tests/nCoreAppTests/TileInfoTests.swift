import XCTest
@testable import NCoreKit
@testable import nCoreApp

@MainActor
final class TileInfoTests: XCTestCase {
    private let film = TMDB.Film(number: 5, series: false, title: "Kitalált film", originalTitle: "", year: 2027)
    private let series = TMDB.Film(number: 6, series: true, title: "Kitalált sorozat", originalTitle: "", year: 2027)
    private struct Down: Error {}
    private var calls: [String] = []

    private func tile(_ title: String = "Kitalalt.2027.1080p-X", _ type: String = "hd_hun") -> Tile {
        Grouping.tiles(["1", "2"].map { id in
            var t = Torrent(id: id, title: title, type: type)
            t.seasons = ReleaseInfo.seasons(in: title)
            return t
        })[0]
    }

    private func lookup(key: Bool = true, text: Bool = true, found: TMDB.Film?, overview: String? = "TMDB", season: String? = nil,
                        page: String? = "nCore", pageID: String? = "tt2", down: Bool = false) -> TileLookup {
        TileLookup(usesTMDB: key, showsTMDBText: text, details: { id in
            self.calls.append("details \(id)")
            return page.map { var d = TorrentDetails(); d.description = $0; d.imdbID = pageID; return d }
        }, film: { self.calls.append("film \($0)"); if down { throw Down() }; return found },
           season: { self.calls.append("season \($1)"); return season },
           overview: { _ in self.calls.append("overview"); return overview },
           trailer: { _ in self.calls.append("trailer"); return URL(string: "https://example.com") })
    }

    private func load(_ l: TileLookup, _ t: Tile? = nil, id: String? = "tt1") async -> TileInfo {
        calls = []
        var last = TileInfo()
        await l.load(t ?? tile(), imdbID: id) { last = $0 }
        XCTAssertFalse(last.loading)
        return last
    }

    func testKnownFilmNeedsNoNCoreRequest() async {
        let i = await load(lookup(found: film))
        XCTAssertEqual(i.description, .init(text: "TMDB", isTMDB: true))
        XCTAssertEqual(i.film, film)
        XCTAssertNotNil(i.trailer)
        XCTAssertEqual(calls, ["film tt1", "overview", "trailer"])
    }

    func testMissingIDComesFromOneDetailsPage() async {
        let i = await load(lookup(found: film), id: nil)
        XCTAssertEqual(i.description?.isTMDB, true)
        XCTAssertEqual(calls, ["details 1", "film tt2", "overview", "trailer"])
    }

    func testFallsBackToNCore() async {
        let own = TileInfo.Description(text: "nCore", isTMDB: false)
        var i = await load(lookup(key: false, found: film))
        XCTAssertEqual(i.description, own)
        XCTAssertNil(i.film, "TMDB-azonosító nélkül nincs filmcsillag")
        XCTAssertEqual(calls, ["details 1"])
        i = await load(lookup(found: film, overview: nil))
        XCTAssertEqual(i.description, own)
        XCTAssertEqual(i.film, film)
        i = await load(lookup(found: nil))
        XCTAssertEqual(i.description, own)
        i = await load(lookup(found: film, pageID: nil), id: nil)
        XCTAssertEqual(i.description, own)
        XCTAssertFalse(calls.contains { $0.hasPrefix("film") })
        i = await load(lookup(text: false, found: film))
        XCTAssertEqual(i.description, own, "kikapcsolt TMDB-leírásnál")
        i = await load(lookup(found: film, down: true))
        XCTAssertEqual(i.description, own)
        XCTAssertFalse(i.failed)
    }

    func testNothingToShow() async {
        var i = await load(lookup(key: false, found: nil, page: " \n"))
        XCTAssertTrue(TileInfoView.isEmpty(i), "csak a kiadások látszanak")
        i = await load(lookup(found: film, page: "", down: true))
        XCTAssertTrue(i.failed, "hiba után újra lehet próbálni")
        i = await load(lookup(key: false, found: nil, page: nil))
        XCTAssertTrue(i.failed)
    }

    func testSeasonThenSeries() async {
        let one = tile("Kitalalt.S02.1080p-X", "hdser"), many = tile("Kitalalt.S01-S03.1080p-X", "hdser")
        var i = await load(lookup(found: series, season: "Évad"), one)
        XCTAssertEqual(i.description?.text, "Évad")
        XCTAssertEqual(calls, ["film tt1", "season 2", "trailer"])
        i = await load(lookup(found: series), one)
        XCTAssertEqual(i.description?.text, "TMDB")
        i = await load(lookup(found: series, season: "Évad"), many)
        XCTAssertEqual(i.description?.text, "TMDB")
        XCTAssertFalse(calls.contains { $0.hasPrefix("season") })
    }

    func testOtherCategoriesNeverReachTMDB() async {
        for type in Category.all.types.filter({ !Category.videoTypes.contains($0) }) + ["xxx_hd", "xxx_xvid"] {
            let i = await load(lookup(found: film), tile("Valami.2027-X", type))
            XCTAssertEqual(i.description, .init(text: "nCore", isTMDB: false), type)
            XCTAssertNil(i.film)
            XCTAssertEqual(calls, ["details 1"], type)
        }
    }

    func testSeasonRequestAndCache() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)/tmdb.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        actor Log { var paths: [String] = []; func add(_ s: String) { paths.append(s) } }
        let log = Log()
        let c = TMDBClient(file: file) { r in
            await log.add(r.url!.path + (r.url!.query!.contains("language=hu-HU") ? " hu" : ""))
            return r.url!.path.hasSuffix("/3") ? (Data(), 404) : (Data(#"{"overview":"\#(r.url!.path.hasSuffix("/1") ? " Szöveg " : "")","episodes":[]}"#.utf8), 200)
        }
        await c.setKey("k")
        for _ in 0..<2 { let t = try await c.seasonOverview(of: series, season: 1); XCTAssertEqual(t, "Szöveg") }
        for n in 2...3 { let t = try await c.seasonOverview(of: series, season: n); XCTAssertNil(t) }
        let none = try await c.seasonOverview(of: film, season: 1)
        XCTAssertNil(none)
        let paths = await log.paths
        XCTAssertEqual(paths, ["/3/tv/6/season/1 hu", "/3/tv/6/season/2 hu", "/3/tv/6/season/3 hu"])
    }
}
