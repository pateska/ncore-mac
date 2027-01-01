import XCTest
@testable import NCoreKit

/// Kitalált adatok, hálózat nélkül.
final class WatchedTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)
    private func at(_ d: Double) -> Date { t0.addingTimeInterval(d * 86400) }
    private let film = MediaIDs(imdb: "tt9900001", tmdb: 11, titles: ["Kék öböl", "Blue Bay"], year: 2020)
    private let show = MediaIDs(imdb: "tt9900002", tmdb: 22, titles: ["Távoli part"], year: 2019)

    private func folder() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: d) }
        return d
    }

    // MARK: Tároló

    func testSourcesAndUndo() throws {
        let dir = try folder()
        var s = WatchedStore(directory: dir)
        try s.add([.init(ids: film, date: at(0), item: "a")], from: .jellyfin)
        try s.add([.init(ids: film, date: at(1))], from: .trakt)
        XCTAssertEqual(s.mark(film, nil)?.sources, [.jellyfin, .trakt])
        try s.setSeen(false, film, [], now: at(5))
        XCTAssertFalse(s.isSeen(film, nil))
        try s.add([.init(ids: film, date: at(1), item: "a")], from: .jellyfin)
        XCTAssertFalse(s.isSeen(film, nil), "a régi lejátszás nem írja felül a „nem láttam” jelölést")
        XCTAssertEqual(WatchedStore(directory: dir).films, s.films)
        try s.add([.init(ids: film, date: at(6), item: "a")], from: .jellyfin)
        XCTAssertTrue(s.isSeen(film, nil))
        try s.remove(.trakt)
        XCTAssertEqual(s.mark(film, nil)?.sources, [.jellyfin])
        try s.remove(.jellyfin)
        XCTAssertTrue(s.isEmpty)

        try s.setSeen(true, show, [Episode(1, 2)], now: at(0))
        XCTAssertTrue(s.isSeen(show, Episode(1, 2)))
        try s.setSeen(false, show, [Episode(1, 2)], now: at(1))
        XCTAssertNil(s.mark(show, Episode(1, 2)))
        XCTAssertTrue(WatchedStore(directory: dir).isEmpty)
    }

    func testMatching() throws {
        var s = WatchedStore(directory: try folder())
        try s.add([.init(ids: film, date: nil)], from: .trakt)
        XCTAssertTrue(s.isSeen(MediaIDs(imdb: "tt9900001"), nil))
        XCTAssertTrue(s.isSeen(MediaIDs(tmdb: 11), nil))
        XCTAssertTrue(s.isSeen(MediaIDs(titles: ["blue bay"], year: 2020), nil))
        XCTAssertFalse(s.isSeen(MediaIDs(titles: ["Blue Bay"], year: 2021), nil))
        XCTAssertFalse(s.isSeen(MediaIDs(titles: ["Blue Bay"]), nil))
        XCTAssertFalse(s.isSeen(MediaIDs(imdb: "tt9900009", titles: ["Blue Bay"], year: 2020), nil), "másik azonosító")
        // Két azonos című közül nem találgat.
        try s.add([.init(ids: MediaIDs(imdb: "tt9900009", titles: ["Blue Bay"], year: 2020), date: nil)], from: .trakt)
        XCTAssertFalse(s.isSeen(MediaIDs(titles: ["Blue Bay"], year: 2020), nil))
        for _ in 0..<3 { try s.add([.init(ids: MediaIDs(titles: ["Blue Bay"], year: 2020), date: nil), .init(ids: MediaIDs(titles: ["Valami"]), date: nil)], from: .jellyfin) }
        XCTAssertEqual(s.films.entries.count, 3, "ismételt frissítés nem szaporít")
    }

    func testMergeThroughIDs() throws {
        var s = WatchedStore(directory: try folder())
        try s.add([.init(ids: MediaIDs(imdb: "tt9900002"), episode: Episode(1, 1), date: at(0)), .init(ids: MediaIDs(tmdb: 22), episode: Episode(1, 2), date: at(1))], from: .trakt)
        XCTAssertEqual(s.series.entries.count, 2)
        try s.add([.init(ids: show, episode: Episode(1, 10), date: at(2))], from: .jellyfin)
        XCTAssertEqual(s.series.entries.count, 1)
        XCTAssertEqual(s.series.entries[0].seen.count, 3)
        XCTAssertEqual(s.series.entries[0].highest, Episode(1, 10))
    }

    func testDropOnlyExplicitlyUnplayed() throws {
        var s = WatchedStore(directory: try folder())
        let other = MediaIDs(imdb: "tt9900005")
        try s.add([.init(ids: film, date: at(0), item: "a"), .init(ids: other, date: at(0), item: "b"), .init(ids: show, episode: Episode(1, 1), date: at(0), item: "c")], from: .jellyfin)
        try s.add([.init(ids: film, date: at(0))], from: .trakt)
        XCTAssertEqual(s.missingItems(from: [.init(ids: show, episode: Episode(1, 1), date: nil, item: "c")]), ["a", "b"])
        try s.drop(unplayed: ["a"], played: ["c"])
        XCTAssertEqual(s.mark(film, nil)?.sources, [.trakt])
        XCTAssertTrue(s.isSeen(other, nil), "a törölt fájl jelölése marad")
        try s.drop(unplayed: ["c"], played: [])
        XCTAssertTrue(s.series.entries.isEmpty)
    }

    func testDamagedFileIsKept() throws {
        let dir = try folder(), bad = Data("{hibás".utf8)
        try bad.write(to: dir.appendingPathComponent("megnezett.json"))
        var s = WatchedStore(directory: dir)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(s.backup)), bad)
        try s.setSeen(true, film, [], now: at(0))
        XCTAssertTrue(WatchedStore(directory: dir).isSeen(film, nil))
    }

    func testTargets() {
        func t(_ title: String, _ type: String) -> WatchTarget? { var t = Torrent(id: "1", title: title, type: type); t.derive(); return WatchTarget(t) }
        XCTAssertEqual(t("Far.Coast.S02E03.1080p.WEB-DL.H.264.HUN-TST", "hdser_hun"), .episodes([Episode(2, 3)]))
        XCTAssertEqual(t("Far.Coast.S02E03E04.1080p.WEB-DL.H.264.HUN-TST", "hdser_hun"), .episodes([Episode(2, 3), Episode(2, 4)]))
        XCTAssertEqual(t("Far.Coast.S02.1080p.WEB-DL.H.264.HUN-TST", "hdser_hun"), .seasons(2...2))
        XCTAssertEqual(t("Blue.Bay.2020.1080p.BluRay.x264-TST", "hd_hun"), .film)
        XCTAssertNil(t("Valami.S01E01.XXX.1080p", "xxx_hd"))
    }

    func testEpisodeSearches() {
        let f = TMDB.Film(show), all = ReleaseSearch.searches(for: f, imdbID: "tt9900002", episode: Episode(2, 3))
        XCTAssertEqual(all.first?.query.field, .imdb)
        XCTAssertTrue(all.contains { $0.query.text.hasSuffix(" S02E03") } && all.contains { $0.query.text.hasSuffix(" S02") })
        func ok(_ title: String) -> Bool { var t = Torrent(id: "1", title: title, type: "hdser_hun"); t.imdbID = "tt9900002"; t.derive(); return all[0].matches(t) }
        XCTAssertTrue(ok("Tavoli.part.S02E03.1080p.WEB-DL-TST"))
        XCTAssertTrue(ok("Tavoli.part.S02.1080p.WEB-DL-TST"))
        XCTAssertFalse(ok("Tavoli.part.S02E04.1080p.WEB-DL-TST"))
        XCTAssertFalse(ok("Tavoli.part.S01.1080p.WEB-DL-TST"))
    }

    func testNextEpisode() async throws {
        let today = Day(2027, 1, 1)
        func e(_ s: Int, _ n: Int, _ d: Day?) -> TMDB.EpisodeInfo { .init(season: s, number: n, name: "", aired: d) }
        let data = [1: [e(1, 1, Day(2026, 1, 1)), e(1, 2, Day(2026, 1, 8))], 2: [e(2, 1, Day(2026, 12, 31)), e(2, 2, Day(2027, 1, 7)), e(2, 3, nil)]]
        func next(_ s: Int, _ n: Int, aired: Episode? = Episode(2, 1), coming: TMDB.EpisodeInfo? = nil, ended: Bool = false, seasons: [Int] = [1, 2]) async throws -> NextEpisode {
            let info = TMDB.SeriesInfo(film: TMDB.Film(show), seasons: seasons, lastAired: aired, coming: coming, ended: ended)
            return try await NextEpisode.find(after: Episode(s, n), in: info, today: today) { guard let d = data[$0] else { throw TMDBError.missing }; return d }
        }
        let soon = e(2, 2, Day(2027, 1, 7)), out = e(2, 2, today)
        let a = [try await next(1, 1), try await next(1, 2), try await next(2, 1, coming: soon), try await next(2, 1), try await next(2, 1, ended: true)]
        XCTAssertEqual(a, [.ready(data[1]![1]), .ready(data[2]![0]), .coming(soon), .waiting, .finished])
        let b = [try await next(2, 1, coming: out), try await next(2, 1, coming: e(2, 2, nil)), try await next(3, 1, aired: Episode(3, 2), seasons: [3]), try await next(2, 1, aired: nil)]
        XCTAssertEqual(b, [.ready(out), .waiting, .unknown, .waiting], "régi gyorsítótár, hiányzó dátum, hiányzó évad")
    }

    /// Hetente jövő sorozat: a mai rész már megjelent, de az összegzés még az előzőnél tart, vagy már a következő hetire ugrott.
    func testEpisodeAiringToday() async throws {
        let today = Day(2027, 1, 1)
        let all = [(3, Day(2026, 12, 25)), (4, today), (5, Day(2027, 1, 8))].map { TMDB.EpisodeInfo(season: 1, number: $0.0, name: "", aired: $0.1) }
        func next(_ n: Int, coming: TMDB.EpisodeInfo) async throws -> NextEpisode {
            try await NextEpisode.find(after: Episode(1, n), in: .init(film: TMDB.Film(show), seasons: [1], lastAired: Episode(1, 3), coming: coming), today: today) { _ in all }
        }
        let results = [try await next(3, coming: all[1]), try await next(3, coming: all[2]), try await next(4, coming: all[2])]
        XCTAssertEqual(results, [.ready(all[1]), .ready(all[1]), .coming(all[2])])
    }

    func testSeriesParsing() throws {
        let s = try TMDB.parseSeries(Data(#"{"id":22,"name":"Távoli part","original_name":"Far","first_air_date":"2019-02-01","seasons":[{"season_number":0},{"season_number":2},{"season_number":1}],"last_episode_to_air":{"season_number":2,"episode_number":4},"next_episode_to_air":{"season_number":2,"episode_number":5,"air_date":"2027-01-09"},"status":"Returning Series"}"#.utf8))
        XCTAssertEqual(s.seasons, [1, 2]); XCTAssertEqual(s.lastAired, Episode(2, 4)); XCTAssertTrue(s.film.series)
        XCTAssertEqual(s.coming?.aired, Day(2027, 1, 9)); XCTAssertFalse(s.ended)
        let e = try TMDB.parseEpisodes(Data(#"{"episodes":[{"episode_number":1,"name":"Kezdet","air_date":"2019-02-01"},{"episode_number":2,"air_date":null}]}"#.utf8), season: 1)
        XCTAssertEqual(e.map(\.aired), [Day(2019, 2, 1), nil])
    }

    func testProgressSurvivesBadData() async throws {
        let s = Server { c in
            switch c.path {
            case "/jf/Shows/NextUp": (#"{"Items":[{"Id":5},{"Id":"e1","Name":"X","SeriesName":"Távoli part","ParentIndexNumber":1,"IndexNumber":2,"SeriesId":"s1"}],"TotalRecordCount":2}"#, 200)
            case "/jf/UserItems/Resume": ("", 404)
            default: ("", 500)
            }
        }
        let played = Server { c in
            c.queryItems!.contains { $0.value == "Series" } ? (#"{"Items":[],"TotalRecordCount":0}"#, 200)
                : (#"{"Items":[{"Id":5},{"Id":"e","Type":"Episode","SeriesName":"A","UserData":{"Played":true}},{"Id":"f","Type":"Episode","SeriesName":"A","ParentIndexNumber":1,"IndexNumber":1,"UserData":{"Played":true}}],"TotalRecordCount":3}"#, 200)
        }
        let h = try await played.client().history(user: "u")
        XCTAssertEqual(h.events.count, 1); XCTAssertEqual(h.skipped, 2)
        let p = try await s.client().progress(user: "u")
        XCTAssertEqual(p.next.map(\.series.title), ["Távoli part"], "a sorozatlista hibája és egy rossz elem sem tünteti el")
        XCTAssertEqual(p.started, [])
        var store = WatchedStore(directory: try folder())
        try store.add([.init(ids: show, episode: Episode(1, 1), date: nil)], from: .jellyfin)
        XCTAssertEqual(store.series.find(title: "távoli part")?.ids, show)
        try store.add([.init(ids: MediaIDs(titles: ["Csak cím"]), episode: Episode(1, 1), date: nil)], from: .jellyfin)
        XCTAssertEqual(store.series.entries.count, 2)
    }

    // MARK: Trakt

    private let history = #"""
    [{"id":1,"watched_at":"2024-03-01T20:00:00.000Z","action":"watch","type":"episode","episode":{"season":1,"number":2,"title":"X","ids":{"imdb":"tt9911111","tmdb":999}},"show":{"title":"Távoli part","year":2019,"ids":{"imdb":"tt9900002","tmdb":22}}},
     {"id":2,"watched_at":"2024-04-01T20:00:00.000Z","action":"scrobble","type":"episode","episode":{"season":1,"number":2},"show":{"title":"Távoli part","year":2019,"ids":{"imdb":"tt9900002","tmdb":22}}},
     {"id":3,"watched_at":"2023-01-05T20:00:00.000Z","type":"movie","movie":{"title":"Kék öböl","year":2020,"ids":{"imdb":"tt9900001","tmdb":11}}},
     {"id":"rossz","watched_at":5}, null]
    """#
    private let movies = #"[{"plays":2,"last_watched_at":"2025-01-05T20:00:00.000Z","movie":{"title":"Kék öböl","year":2020,"ids":{"imdb":"tt9900001","tmdb":11}}}]"#
    private let shows = #"[{"plays":9,"last_watched_at":"2025-01-05T20:00:00.000Z","show":{"title":"Másik","year":2018,"ids":{"tmdb":33}}},{"last_watched_at":"2025-01-05T20:00:00.000Z","show":{"title":"Harmadik","year":2018,"ids":{"tmdb":34}},"seasons":[{"number":1,"episodes":[{"number":4,"plays":1,"last_watched_at":"2025-01-05T20:00:00.000Z"}]}]}]"#

    /// Tömörítés nélküli csomag.
    private func zip(_ files: [(String, String)]) -> Data {
        func le(_ v: Int, _ n: Int) -> Data { Data((0..<n).map { UInt8(truncatingIfNeeded: v >> (8 * $0)) }) }
        var out = Data(), central = Data()
        for (n, text) in files {
            let name = Data(n.utf8), d = Data(text.utf8)
            let common = le(0, 2) + le(0, 2) + le(0, 4) + le(Int(SubtitleArchive.crc32(d)), 4) + le(d.count, 4) + le(d.count, 4) + le(name.count, 2) + le(0, 2)
            central += le(0x02014B50, 4) + le(20, 2) + le(20, 2) + common + le(0, 2) + le(0, 2) + le(0, 2) + le(0, 4) + le(out.count, 4) + name
            out += le(0x04034B50, 4) + le(20, 2) + common + name + d
        }
        return out + central + le(0x06054B50, 4) + le(0, 4) + le(files.count, 2) + le(files.count, 2) + le(central.count, 4) + le(out.count, 4) + le(0, 2)
    }

    func testTraktExport() throws {
        let i = try TraktImport(zip([("export/watched-history-1.json", history), ("export/watched-movies-1.json", movies), ("watched-shows.json", shows),
                                     ("watched-playback.json", history.replacingOccurrences(of: "22}", with: "77}")), ("collection-movies.json", movies.replacingOccurrences(of: "9900001", with: "9900008")),
                                     ("ratings-movies.json", #"[{"rated_at":"2024-01-01T00:00:00Z","movie":{"title":"Q","year":2000,"ids":{"tmdb":5}}}]"#), ("history-2.json", "{hibás")]), name: "trakt.zip")
        XCTAssertEqual([i.films, i.episodes, i.series], [1, 2, 2], "teljes sorozatot sosem jelöl meg")
        XCTAssertEqual(i.unreadable, ["history-2.json"])
        XCTAssertEqual(i.period?.upperBound, JellyfinClient.date("2025-01-05T20:00:00Z"))
        let e = try XCTUnwrap(i.events.first { $0.episode == Episode(1, 2) })
        XCTAssertEqual(e.ids.imdb, "tt9900002", "nem a rész azonosítója")
        XCTAssertEqual(e.date, JellyfinClient.date("2024-04-01T20:00:00Z"))

        var s = WatchedStore(directory: try folder())
        try s.add(i.events, from: .trakt)
        let once = s
        try s.add(i.events, from: .trakt)
        XCTAssertEqual(s, once)
        XCTAssertEqual(try TraktImport(Data(history.utf8), name: "valami.json").episodes, 1)
    }

    func testTraktErrors() {
        XCTAssertThrowsError(try TraktImport(zip([("lists-a.json", "[]"), ("profil.json", "{}")]), name: "a.zip")) { XCTAssertEqual($0 as? TraktImportError, .nothing(["lists-a.json", "profil.json"])) }
        XCTAssertThrowsError(try TraktImport(Data("PK hibás".utf8), name: "a.zip")) { XCTAssertEqual($0 as? TraktImportError, .damaged) }
        XCTAssertThrowsError(try TraktImport(Data("nem json".utf8), name: "a.json")) { XCTAssertEqual($0 as? TraktImportError, .damaged) }
    }

    // MARK: Jellyfin

    func testAddresses() {
        func u(_ s: String) -> String? { JellyfinAddress(s)?.url.absoluteString }
        XCTAssertEqual(u("192.168.1.10:8096"), "http://192.168.1.10:8096")
        XCTAssertEqual(u(" nas.local:8096/jellyfin/ "), "http://nas.local:8096/jellyfin")
        XCTAssertEqual(u("media.example.com"), "https://media.example.com")
        XCTAssertEqual(u("http://nas:8096/jf/web/index.html#/home"), "http://nas:8096/jf")
        XCTAssertNil(u("")); XCTAssertNil(u("ftp://nas")); XCTAssertNil(u("http://a:b@nas"))
        XCTAssertEqual(JellyfinAddress("http://media.example.com")?.isExposed, true)
        XCTAssertEqual(JellyfinAddress("http://172.32.0.1")?.isExposed, true)
        for s in ["http://nas", "http://10.0.0.2", "http://172.20.0.1", "https://media.example.com", "http://[fe80::1]:8096"] { XCTAssertEqual(JellyfinAddress(s)?.isExposed, false, s) }
    }

    private final class Server: @unchecked Sendable {
        private let lock = NSLock()
        private var log: [URLRequest] = []
        var requests: [URLRequest] { lock.withLock { log } }
        let answer: @Sendable (URLComponents) -> (String, Int)
        init(_ answer: @escaping @Sendable (URLComponents) -> (String, Int)) { self.answer = answer }
        func client(token: String? = "t/k") -> JellyfinClient {
            JellyfinClient(address: URL(string: "http://nas:8096/jf")!, device: "D-1", version: "0.10", token: token) { r in
                self.lock.withLock { self.log.append(r) }
                let (s, code) = self.answer(URLComponents(url: r.url!, resolvingAgainstBaseURL: false)!)
                return (Data(s.utf8), code, code == 302 ? "https://uj.example.com/jf/System/Info/Public?a=1" : nil)
            }
        }
    }

    func testQuickConnect() async throws {
        let s = Server { c in
            switch c.path {
            case "/jf/System/Info/Public": (#"{"ServerName":"Teszt","Version":"10.11.0","Id":"s"}"#, 200)
            case "/jf/QuickConnect/Enabled": ("true", 200)
            case "/jf/QuickConnect/Initiate": (#"{"Secret":"a+b","Code":"123456","Authenticated":false}"#, 200)
            case "/jf/QuickConnect/Connect": (#"{"Authenticated":true,"Secret":"a+b","Code":"123456"}"#, 200)
            case "/jf/Users/AuthenticateWithQuickConnect": (#"{"AccessToken":"titok","User":{"Id":"u1","Name":"Minta"}}"#, 200)
            default: ("", 404)
            }
        }
        let c = s.client(token: nil)
        let name = try await c.serverName(), q = try await c.startQuickConnect(), ok = try await c.isApproved(q)
        XCTAssertTrue(ok); XCTAssertEqual(q.code, "123456")
        let r = try await c.signIn(q, serverName: name)
        XCTAssertEqual(r.token, "titok"); XCTAssertEqual(r.0.userID, "u1")
        XCTAssertTrue(s.requests[3].url!.absoluteString.hasSuffix("secret=a%2Bb"))
        for r in s.requests {
            XCTAssertEqual(r.value(forHTTPHeaderField: "Authorization"), #"MediaBrowser Client="nCore%20Mac", Device="Mac", DeviceId="D-1", Version="0.10""#)
            XCTAssertFalse(r.allHTTPHeaderFields!.keys.contains { $0.lowercased().hasPrefix("x-emby") })
            XCTAssertFalse(r.url!.absoluteString.contains("api_key"))
        }
        XCTAssertTrue(JellyfinClient.authorization(device: "D", version: "1", token: "t/\"k").hasSuffix(#"Token="t%2F%22k""#))
    }

    func testJellyfinErrors() async {
        func error(_ code: Int, _ body: String = "", _ f: (JellyfinClient) async throws -> Void) async -> JellyfinError? { do { try await f(Server { _ in (body, code) }.client()); return nil } catch { return error as? JellyfinError } }
        let off = await error(200, "false") { _ = try await $0.startQuickConnect() }
        let web = await error(200, "<html>") { _ = try await $0.serverName() }
        let moved = await error(302) { _ = try await $0.serverName() }
        let expired = await error(404) { _ = try await $0.isApproved(.init(secret: "a", code: "1")) }
        let login = await error(401) { _ = try await $0.signIn(user: "a", password: "b", serverName: "") }
        let token = await error(401) { _ = try await $0.watched(user: "u") }
        XCTAssertEqual([off, web, moved, expired, login, token], [.quickConnectOff, .notJellyfin, .redirected("https://uj.example.com/jf"), .codeExpired, .badLogin, .unauthorized])
    }

    func testWatchedPages() async throws {
        let s = Server { c in
            func q(_ n: String) -> String { c.queryItems?.first { $0.name == n }?.value ?? "" }
            if q("includeItemTypes") == "Series" { return (#"{"Items":[{"Id":"s1","Name":"Távoli part","ProductionYear":2019,"Type":"Series","ProviderIds":{"IMDB":"tt9900002","Tmdb":"22"}}],"TotalRecordCount":1}"#, 200) }
            return q("startIndex") == "0"
                ? (#"{"Items":[{"Id":"m1","Name":"Kék öböl","ProductionYear":2020,"Type":"Movie","ProviderIds":{"Imdb":"tt9900001"},"UserData":{"Played":true,"LastPlayedDate":"2026-12-30T18:10:00.1234567Z"}}],"TotalRecordCount":2}"#, 200)
                : (#"{"Items":[{"Id":"e1","Name":"X","Type":"Episode","SeriesId":"s1","SeriesName":"Távoli part","ParentIndexNumber":1,"IndexNumber":3,"IndexNumberEnd":4,"ProviderIds":{"Imdb":"tt9911111"},"UserData":{"Played":true}}],"TotalRecordCount":2}"#, 200)
        }
        let e = try await s.client().watched(user: "u")
        XCTAssertEqual(e.map(\.episode), [nil, Episode(1, 3), Episode(1, 4)])
        XCTAssertEqual(e[1].ids.imdb, "tt9900002")
        XCTAssertNotNil(e[0].date)
        XCTAssertTrue(s.requests.allSatisfy { $0.httpMethod == "GET" })
        // Félbeszakadt lista nem számít.
        let half = Server { c in c.queryItems!.contains { $0.name == "startIndex" && $0.value == "0" } ? (#"{"Items":[{"Id":"m1","Type":"Movie"}],"TotalRecordCount":5}"#, 200) : (#"{"Items":[],"TotalRecordCount":5}"#, 200) }
        do { _ = try await half.client().watched(user: "u"); XCTFail() } catch { XCTAssertEqual(error as? JellyfinError, .unreachable) }
        let state = Server { _ in (#"{"Items":[{"Id":"a","UserData":{"Played":false}},{"Id":"b","UserData":{"Played":true}}],"TotalRecordCount":2}"#, 200) }
        let r = try await state.client().state(of: ["a", "b", "torolt"], user: "u")
        XCTAssertEqual(r.unplayed, ["a"]); XCTAssertEqual(r.played, ["b"])
    }
}
