import XCTest
@testable import NCoreKit
@testable import nCoreApp

@MainActor
final class NewPagesTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "ncore-teszt-\(UUID().uuidString)"
    override func setUp() async throws { defaults = UserDefaults(suiteName: suite) }
    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    private func until(_ what: String, _ test: () -> Bool) async throws {
        for _ in 0..<500 where !test() { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(test(), what)
    }

    private actor Calls {
        var all: [DiscoverRequest] = []
        func add(_ r: DiscoverRequest) { all.append(r) }
    }

    private nonisolated static func films(_ n: Int, pages: Int = 1) -> TMDB.FilmPage {
        try! TMDB.parseFilms(Data("{\"page\":1,\"total_pages\":\(pages),\"results\":[{\"id\":\(n),\"title\":\"Film \(n)\",\"poster_path\":\"/x.jpg\"}]}".utf8), series: false)
    }

    // MARK: Felfedezés

    func testLateAnswerIsDropped() async throws {
        let c = DiscoverCenter(defaults: defaults, fetch: { r, _ in
            guard case .filter(let f) = r, f.country == "HU" else { return Self.films(2) }
            // A megszakítást figyelmen kívül hagyó, későn érkező válasz.
            await withCheckedContinuation { k in DispatchQueue.global().asyncAfter(deadline: .now() + 0.15) { k.resume() } }
            return Self.films(1)
        }, genres: { _ in [] }, wait: {})
        c.filter.country = "HU"
        c.show()
        try await Task.sleep(for: .milliseconds(30))
        c.filter.country = "DE"
        try await until("új válasz") { !c.films.isEmpty }
        XCTAssertEqual(c.films.map(\.number), [2])
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(c.films.map(\.number), [2])
        XCTAssertFalse(c.loading)
    }

    func testDebounceAndRemember() async throws {
        let calls = Calls()
        let c = DiscoverCenter(defaults: defaults, fetch: { r, _ in await calls.add(r); return Self.films(1) }, genres: { _ in [] }, wait: { try await Task.sleep(for: .milliseconds(60)) })
        c.filter.minimumScore = 5
        try await Task.sleep(for: .milliseconds(90))
        var n = await calls.all.count
        XCTAssertEqual(n, 0, "megnyitás előtt semmit nem kér")
        c.show()
        try await until("első") { c.page == 1 }
        for s in 6...9 { c.filter.minimumScore = s }
        try await until("második") { c.page == 1 && !c.loading }
        n = await calls.all.count
        XCTAssertEqual(n, 2, "négy gyors váltásból egy kérés")
        XCTAssertEqual(DiscoverCenter(defaults: defaults).filter.minimumScore, 9)
        c.text = "  "
        XCTAssertFalse(c.loading, "a szóköz nem keresés")
        c.text = "Minta"
        XCTAssertTrue(c.searchesTitle)
        try await until("cím") { !c.loading }
        let last = await calls.all.last
        XCTAssertEqual(last, .title("Minta", series: false))
    }

    func testPagingContinuesAfterError() async throws {
        let failing = Flag()
        let c = DiscoverCenter(defaults: defaults, fetch: { _, p in
            if p == 2, await failing.take() { throw TMDBError.failed }
            return Self.films(p, pages: 2)
        }, genres: { _ in [] }, wait: {})
        c.show()
        try await until("1") { c.page == 1 }
        c.loadMore()
        try await until("hiba") { c.error != nil }
        c.loadMore()
        try await until("2") { c.page == 2 }
        XCTAssertEqual(c.films.map(\.number), [1, 2])
        XCTAssertFalse(c.hasMore)
    }

    private actor Flag { var on = true; func take() -> Bool { defer { on = false }; return on } }

    // MARK: Fiók

    func testAccountStates() async throws {
        var page = HitRunPage()
        var h = HitRun(id: "1"); (h.remaining, h.ratio) = ("5ó", "0.2")
        page.torrents = [h]
        let c = AccountCenter(profile: { Account(name: "Minta", ratio: "2,41") }, page: { page })
        c.load(hitRuns: false)
        try await until("profil") { !c.loading }
        XCTAssertNil(c.owing)
        c.load(hitRuns: true)
        try await until("lista") { !c.loading }
        XCTAssertEqual(c.owing, 1)
        c.update(Account(ratio: "2,50"))
        XCTAssertEqual(c.account, Account(name: "Minta", ratio: "2,50"))
        c.update(Account(name: "Masik"))
        XCTAssertEqual(c.account, Account(name: "Masik"), "más fiók adata nem keveredik")
        XCTAssertNil(c.owing)
        c.signedOut()
        XCTAssertEqual(c.account, Account())
    }

    func testAccountErrors() async throws {
        let broken = AccountCenter(profile: { throw NCoreError.unexpectedPage }, page: { throw NCoreError.unexpectedPage })
        broken.update(Account(name: "Minta"))
        broken.load(hitRuns: true)
        try await until("hiba") { !broken.loading }
        XCTAssertEqual(broken.account.name, "Minta")
        XCTAssertNil(broken.owing, "ismeretlen szám nem nulla")
        XCTAssertTrue(broken.state == .signedIn)
        let out = AccountCenter(profile: { throw NCoreError.notLoggedIn }, page: { HitRunPage() })
        out.load(hitRuns: true)
        try await until("kilépve") { !out.loading }
        XCTAssertTrue(out.state == .signedOut)
    }

    // MARK: Oldalsáv

    func testGroupState() {
        var g = SidebarGroups()
        XCTAssertTrue(g["ncore"] && g["tmdb"] && g["feliratok"])
        XCTAssertFalse(g["kat:Film"])
        g["tmdb"] = false
        g["kat:Film"] = true
        let again = SidebarGroups(rawValue: g.rawValue)!
        XCTAssertFalse(again["tmdb"])
        XCTAssertTrue(again["kat:Film"] && again["ncore"])
        g["tmdb"] = true
        g["kat:Film"] = false
        XCTAssertEqual(g, SidebarGroups())
    }

    // MARK: SubDL-kereső

    func testFinderPicksTitleThenSearches() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let center = SubtitleCenter(client: SubDLClient { r in
            let en = r.url!.query?.contains("languages=EN") == true
            return (Data((en ? #"{"subtitles":[{"release_name":"Minta.2020.WEB-X","n_id":"n1","url":"/subtitle/n1.zip"}]}"# : #"{"subtitles":[]}"#).utf8), 200)
        }, directory: dir, folder: { dir }, wait: { _ in })
        func title(_ id: String, series: Bool = false) -> SubtitleTitle { SubtitleTitle(id: id, imdbID: nil, name: "Minta", originalName: nil, year: 2020, series: series, count: nil) }
        var answer = [title("sd1"), title("sd2", series: true)]
        let f = SubtitleFinder(center: center, defaults: defaults) { _, _ in answer }
        f.text = "Minta"
        f.submit()
        XCTAssertEqual(f.error, .noKey)
        await center.useKey("k")
        f.submit()
        try await until("címek") { f.titles?.count == 2 }
        XCTAssertNil(f.selected)
        f.select(answer[1])
        XCTAssertNil(f.query, "sorozatnál előbb évad és rész adható meg")
        f.select(answer[0])
        try await until("feliratok") { center.found[SubtitleFinder.id]?.items.count == 1 }
        XCTAssertTrue(center.offersTranslation(SubtitleFinder.id))
        f.toggle(.hungarian)
        f.find()
        try await until("angol") { center.found[SubtitleFinder.id]?.loading == false }
        XCTAssertFalse(center.offersTranslation(SubtitleFinder.id), "magyar keresés nélkül nem tudni, van-e már magyar")
        f.toggle(.english)
        XCTAssertEqual(f.languages, [.english], "egy nyelv mindig marad")
        XCTAssertEqual(SubtitleFinder(center: center, defaults: defaults).languages, [.english])
        answer = [title("sd3")]
        f.submit()
        try await until("egyetlen cím magától") { f.selected?.id == "sd3" }
    }
}
