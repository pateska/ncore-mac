import XCTest
@testable import NCoreKit
@testable import nCoreApp

@MainActor
final class WatchCenterTests: XCTestCase {
    /// A kitalált szerver állapota; a tesztek menet közben módosítják.
    private final class Fake: @unchecked Sendable {
        private let lock = NSLock()
        private var _token: String?, _played = true, _status = 200, _quick = true, _approved = false, _resume: String?, _info: [Int: TMDB.SeriesInfo] = [:], _log: [String] = [], _now = Date(timeIntervalSince1970: 1_800_000_000)
        private func g<T>(_ f: () -> T) -> T { lock.withLock(f) }
        var token: String? { get { g { _token } } set { g { _token = newValue } } }
        var played: Bool { get { g { _played } } set { g { _played = newValue } } }
        var status: Int { get { g { _status } } set { g { _status = newValue } } }
        var quick: Bool { get { g { _quick } } set { g { _quick = newValue } } }
        var approved: Bool { get { g { _approved } } set { g { _approved = newValue } } }
        var resume: String? { get { g { _resume } } set { g { _resume = newValue } } }
        var info: [Int: TMDB.SeriesInfo] { get { g { _info } } set { g { _info = newValue } } }
        var now: Date { get { g { _now } } set { g { _now = newValue } } }
        var log: [String] { get { g { _log } } set { g { _log = newValue } } }

        func answer(_ r: URLRequest) -> (Data, Int, String?) {
            let c = URLComponents(url: r.url!, resolvingAgainstBaseURL: false)!, q = Dictionary((c.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
            g { _log.append("\(r.httpMethod!) \(c.path)") }
            if status != 200 { return (Data(), status, nil) }
            func list(_ items: [String]) -> String { #"{"Items":[\#(items.joined(separator: ","))],"TotalRecordCount":\#(items.count)}"# }
            let film = #"{"Id":"m1","Name":"Kék öböl","ProductionYear":2020,"Type":"Movie","ProviderIds":{"Imdb":"tt9900001"},"UserData":{"Played":\#(played)}}"#
            let text: String = switch c.path {
            case "/System/Info/Public": #"{"ServerName":"Teszt","Version":"10.11.0","Id":"s"}"#
            case "/QuickConnect/Enabled": "\(quick)"
            case "/QuickConnect/Initiate": #"{"Secret":"s","Code":"123456"}"#
            case "/QuickConnect/Connect": #"{"Authenticated":\#(approved)}"#
            case "/Users/AuthenticateWithQuickConnect", "/Users/AuthenticateByName": #"{"AccessToken":"tk","User":{"Id":"u1","Name":"Minta"}}"#
            case "/Shows/NextUp": list([#"{"Id":"e9","Name":"Vihar","Type":"Episode","SeriesId":"s1","ParentIndexNumber":1,"IndexNumber":2}"#])
            case "/UserItems/Resume": list(resume.map { [$0] } ?? [])
            case "/Items" where q["includeItemTypes"] == "Series": list([#"{"Id":"s1","Name":"Távoli part","ProductionYear":2019,"ProviderIds":{"Tmdb":"22"}}"#])
            case "/Items" where q["ids"] != nil: list([film])
            case "/Items": list(played ? [film] : [])
            default: ""
            }
            return (Data(text.utf8), 200, nil)
        }
    }

    private let fake = Fake()

    private func make() throws -> WatchCenter {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), name = "ncore-teszt-\(UUID().uuidString)"
        addTeardownBlock { try? FileManager.default.removeItem(at: dir); UserDefaults().removePersistentDomain(forName: name) }
        let fake = fake
        return WatchCenter(directory: dir, defaults: UserDefaults(suiteName: name)!, outside: .init(
            transport: { fake.answer($0) }, readToken: { fake.token }, writeToken: { fake.token = $0; return true },
            find: { _ in TMDB.Film(MediaIDs(tmdb: 33, titles: ["Messzi fény"], year: 2018)) },
            series: { n, _ in fake.log.append("series \(n)"); return fake.info[n] ?? TMDB.SeriesInfo(film: TMDB.Film(MediaIDs(tmdb: n, titles: ["Sorozat \(n)"], year: 2018)), seasons: [1], lastAired: Episode(1, 3)) },
            episodes: { n, s in fake.log.append("episodes \(n) \(s)"); return (1...4).map { .init(season: s, number: $0, name: "\($0). rész", aired: $0 < 4 ? Day(2020, 1, $0) : Day(2099, 1, 1)) } },
            now: { fake.now }, pollEvery: .milliseconds(5)))
    }

    private func until(_ what: String, _ f: () -> Bool) async throws {
        for _ in 0..<400 where !f() { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(f(), what)
    }

    private func connected() async throws -> WatchCenter {
        let c = try make()
        fake.approved = true
        c.connect("nas:8096")
        try await until("csatlakozás és frissítés") { c.session != nil && c.lastSync != nil && !c.syncing }
        return c
    }

    private let film = MediaIDs(imdb: "tt9900001"), other = MediaIDs(imdb: "tt9900003", titles: ["Messzi fény"], year: 2018)

    func testQuickConnectAndSync() async throws {
        let c = try make()
        c.connect("nas:8096")
        try await until("kód") { c.login == .code(.init(secret: "s", code: "123456")) }
        XCTAssertNil(c.session)
        fake.approved = true
        try await until("frissítés") { c.lastSync != nil && !c.syncing }
        XCTAssertEqual(fake.token, "tk")
        XCTAssertTrue(c.store.isSeen(film, nil))
        fake.log = []
        c.activate()
        XCTAssertFalse(c.syncing, "negyedórán belül nem kérdez újra")
        fake.now += 16 * 60
        c.activate()
        XCTAssertTrue(c.syncing)
        try await until("kész") { !c.syncing }
        XCTAssertTrue(fake.log.allSatisfy { $0.hasPrefix("GET") }, "a Jellyfinbe nem ír")
    }

    func testFailuresKeepMarks() async throws {
        let c = try await connected()
        fake.status = 503
        c.sync()
        try await until("hiba") { !c.syncing }
        XCTAssertNotNil(c.syncError); XCTAssertFalse(c.needsReconnect)
        XCTAssertTrue(c.store.isSeen(film, nil))
        (fake.status, fake.played) = (200, false)
        c.sync()
        try await until("kész") { !c.syncing }
        XCTAssertFalse(c.store.isSeen(film, nil), "a Jellyfinben visszavont megnézés itt is eltűnik")
        fake.status = 401
        c.sync()
        try await until("401") { !c.syncing }
        XCTAssertTrue(c.needsReconnect)
        fake.status = 200; fake.log = []
        c.disconnect(removingMarks: true)
        XCTAssertNil(c.session); XCTAssertNil(fake.token)
        try await until("kijelentkezés") { self.fake.log == ["POST /Sessions/Logout"] }
    }

    func testPasswordFallbackAndWarning() async throws {
        let c = try make()
        fake.quick = false
        c.connect("http://media.example.com")
        guard case .exposed(let a)? = c.login else { return XCTFail() }
        XCTAssertEqual(fake.log, [], "figyelmeztetés előtt semmit nem küld")
        c.connect(a)
        try await until("jelszó") { c.login == .password }
        c.signIn(user: "minta", password: "p")
        try await until("belépve") { c.session != nil }
    }

    func testUndoNote() async throws {
        let c = try await connected()
        XCTAssertNotNil(c.setSeen(false, film, []))
        XCTAssertFalse(c.store.isSeen(film, nil))
        XCTAssertNil(c.setSeen(true, film, []))
        XCTAssertTrue(c.store.isSeen(film, nil))
    }

    func testUpNext() async throws {
        let c = try await connected()
        c.useTMDB(true)
        _ = c.setSeen(true, other, [Episode(1, 1)])
        fake.log = []
        c.loadUpNext()
        try await until("lista") { c.upNextLoaded && !c.upNextLoading }
        XCTAssertEqual(c.upNext.map(\.episode), [Episode(1, 2), Episode(1, 2)])
        XCTAssertEqual(c.upNext.map(\.name), ["2. rész", "Vihar"], "a dátum nélküli a végén")
        // Az utolsó leadott rész után nincs mit folytatni, és évadot sem kér hozzá.
        _ = c.setSeen(true, other, [Episode(1, 3)])
        fake.log = []
        c.loadUpNext()
        try await until("újra") { !c.upNextLoading }
        XCTAssertEqual(c.upNext.count, 1)
        XCTAssertFalse(fake.log.contains("episodes 33 1"))
        let page = ReleasePage(source: .episode(c.upNext[0]))
        XCTAssertEqual(page.itemID, c.upNext[0].id)
        XCTAssertNotEqual(page.id, page.itemID, "azonos azonosítóval a rács nem rajzolná ki a lapot")
        let jellyfinOnly = c.upNext[0].ids
        XCTAssertNil(c.hide(true, jellyfinOnly))
        c.loadUpNext()
        try await until("elrejtve") { !c.upNextLoading }
        XCTAssertEqual(c.upNext, [])
        XCTAssertEqual(c.hidden.count, 1)
    }

    private func load(_ c: WatchCenter) async throws {
        c.loadUpNext()
        try await until("lista") { c.upNextLoaded && !c.upNextLoading }
    }

    /// A bejelentett hiba: a legutóbb nézett, naprakész sorozatok szó nélkül kimaradtak.
    func testUpToDateSeriesStayVisible() async throws {
        let c = try make()
        c.useTMDB(true)
        func info(_ n: Int, coming: Day? = nil, ended: Bool = false) -> TMDB.SeriesInfo {
            .init(film: TMDB.Film(MediaIDs(tmdb: n, titles: ["Sorozat \(n)"], year: 2018)), seasons: [1], lastAired: Episode(1, 3),
                  coming: coming.map { .init(season: 1, number: 4, name: "", aired: $0) }, ended: ended)
        }
        fake.info = [41: info(41, coming: Day(2030, 2, 3)), 42: info(42), 43: info(43, ended: true), 45: info(45, coming: Day(2030, 1, 3))]
        for n in [41, 42, 43, 45] { _ = c.setSeen(true, MediaIDs(tmdb: n, titles: ["Sorozat \(n)"], year: 2018), [Episode(1, 3)]) }
        _ = c.setSeen(true, MediaIDs(titles: ["Ismeretlen"], year: 2018), [Episode(1, 1)])
        try await load(c)
        XCTAssertEqual(c.upNext, [])
        XCTAssertEqual(c.coming.map(\.title), ["Sorozat 45", "Sorozat 41"], "dátum szerint")
        XCTAssertEqual(c.coming.first?.status, "S01E04 – 2030. január 3.")
        XCTAssertEqual(c.waiting, ["Sorozat 42"])
        XCTAssertEqual(c.unresolved, [.noID: ["Ismeretlen"]])
        XCTAssertFalse(c.notes.contains { $0.contains("Sorozat 43") }, "a befejezett kimarad")
        c.useTMDB(false)
        try await load(c)
        XCTAssertEqual(c.unresolved[.noKey]?.count, 5)
    }

    func testStartedEpisodeAndOrder() async throws {
        let c = try await connected()
        c.useTMDB(true)
        _ = c.setSeen(true, other, [Episode(1, 1)])
        // Most kezdett sorozat, még egyetlen befejezett rész nélkül.
        fake.resume = #"{"Id":"r1","Name":"Kezdet","Type":"Episode","SeriesId":"s7","SeriesName":"Új sorozat","ParentIndexNumber":1,"IndexNumber":1,"UserData":{"Played":false,"LastPlayedDate":"2030-01-01T10:00:00.0000000Z"}}"#
        try await load(c)
        XCTAssertEqual(c.upNext.map(\.ids.title), ["Új sorozat", "Messzi fény", "Távoli part"], "legutóbb nézett elöl, dátum nélküli a végén")
        XCTAssertEqual(c.upNext.first?.status, "Itt tartasz: S01E01")
    }

    func testNextUpAgainstNewerHistory() async throws {
        let c = try await connected()
        c.useTMDB(true)
        let s = MediaIDs(tmdb: 22)
        fake.info = [22: .init(film: TMDB.Film(MediaIDs(tmdb: 22, titles: ["Távoli part"])), seasons: [1], lastAired: Episode(1, 3))]
        // A Jellyfin az S01E02-nél tart, de máshol már az S01E03 is megvolt.
        _ = c.setSeen(true, s, [Episode(1, 3)])
        try await load(c)
        XCTAssertEqual(c.upNext, [])
        XCTAssertEqual(c.waiting, ["Távoli part"])
    }

    func testSyncRefreshesOpenPage() async throws {
        let c = try await connected()
        let before = (c.revision, c.syncs)
        c.sync()
        try await until("kész") { !c.syncing }
        XCTAssertEqual(c.revision, before.0)
        XCTAssertEqual(c.syncs, before.1 + 1, "változatlan megnézetteknél is újratölt a nyitott lap")
    }

    func testSeasonPack() async throws {
        let c = try make()
        c.useTMDB(true)
        var t = Torrent(id: "1", title: "Distant.Light.S01.1080p.WEB-DL.H.264.HUN-TST", type: "hdser_hun"); t.derive()
        _ = c.setSeen(true, other, [Episode(1, 1), Episode(1, 2)])
        XCTAssertTrue(c.needsSeason(t, imdbID: other.imdb))
        c.prepare(t, imdbID: other.imdb)
        try await until("lekérés") { self.fake.log.contains("episodes 33 1") }
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertFalse(c.isSeen(t, imdbID: other.imdb))
        _ = c.setSeen(true, other, [Episode(1, 3)])
        XCTAssertTrue(c.isSeen(t, imdbID: other.imdb), "a még le nem adott rész nem hiányzik")
        c.prepare(t, imdbID: other.imdb)
        XCTAssertEqual(fake.log.filter { $0 == "episodes 33 1" }.count, 1)
    }
}
