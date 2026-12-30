import XCTest
@testable import NCoreKit

final class SavedFilmTests: XCTestCase {
    private var dir: URL!
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000), hour: TimeInterval = 3600
    private let dune = TMDB.Film(number: 1, series: false, title: "Dűne: Harmadik rész", originalTitle: "Dune: Part Three", year: 2026, poster: "/p.jpg", score: 8.1)
    private let dark = TMDB.Film(number: 1, series: true, title: "Sötétség", originalTitle: "Dark", year: 2017)
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: dir) }
    private var file: URL { dir.appendingPathComponent("kedvencek.json") }
    private func release(_ title: String, imdb: String? = nil, type: String = "hd") -> Torrent {
        var t = Torrent(id: "9")
        t.title = title
        t.type = type
        t.imdbID = imdb
        t.derive()
        return t
    }

    // MARK: Tárolás

    /// A 0.6-os app által írt fájl.
    private let v1 = Data(#"""
    {
      "items" : [
        {
          "altTitle" : "Dűne", "cover" : "https://e.com/c.jpg", "id" : "42", "imdbID" : "tt1160419", "leechers" : 1,
          "seeders" : 6, "siteScore" : 8.1, "size" : "12 GiB", "title" : "Dune.2021.1080p.BluRay-X", "type" : "hd_hun",
          "uploaded" : "2026-12-29 20:00:12", "uploader" : "Anonymous"
        },
        {
          "altTitle" : "", "id" : "7", "leechers" : 0, "seeders" : 0, "size" : "", "title" : "Album", "type" : "mp3", "uploaded" : "", "uploader" : ""
        }
      ],
      "version" : 1
    }
    """#.utf8)

    func testMigrationKeepsTorrentsAndBacksUpFirst() throws {
        let copy = dir.appendingPathComponent("kedvencek-v1.json")
        try v1.write(to: file)
        var store = FavouritesStore(directory: dir)
        XCTAssertNil(store.backup)
        let before = store.torrents
        XCTAssertEqual(before.map(\.id), ["42", "7"])
        XCTAssertEqual(try Data(contentsOf: file), v1, "a megnyitás még nem ír")
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))

        try store.toggle(dune)
        XCTAssertEqual(try Data(contentsOf: copy), v1)
        let again = FavouritesStore(directory: dir)
        XCTAssertEqual(again.torrents, before)
        XCTAssertEqual(again.films.map(\.film), [dune])
        try store.toggle(dark)
        XCTAssertEqual(try Data(contentsOf: copy), v1, "a másolat később sem változik")
    }

    func testEmptyV1AndFailedBackup() throws {
        try Data(#"{"items" : [], "version" : 1}"#.utf8).write(to: file)
        var store = FavouritesStore(directory: dir)
        XCTAssertNil(store.backup)
        // Ha a másolat nem készülhet el, a régi fájlhoz sem nyúl.
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: dir.path)
        XCTAssertThrowsError(try store.toggle(dune))
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        XCTAssertTrue(store.films.isEmpty)
        try store.toggle(dune)
        XCTAssertEqual(FavouritesStore(directory: dir).films.count, 1)
    }

    func testFilmsAreStoredByTypeAndNumber() throws {
        var store = FavouritesStore(directory: dir)
        try store.toggle(dune)
        try store.toggle(dark)
        XCTAssertEqual(store.films.map(\.id), ["tv:1", "movie:1"], "azonos szám, más típus")
        try store.setIMDbID("tt5753856", for: "tv:1")
        XCTAssertFalse(try store.record("movie:1", .init(found: false, imdbID: nil), at: t0))
        let again = FavouritesStore(directory: dir)
        XCTAssertEqual(again.films, store.films)
        XCTAssertEqual(again.film("movie:1")?.checked, t0)
        try store.toggle(dark)
        XCTAssertNil(store.film("tv:1"))
        XCTAssertFalse(try store.record("tv:1", .init(found: true, imdbID: nil), at: t0), "közben törölt film")
    }

    // MARK: Állapot és értesítés

    func testNotifiesOnceAndOnlyWhenItAppears() throws {
        var store = FavouritesStore(directory: dir)
        try store.toggle(dune)
        XCTAssertFalse(try store.record(dune.id, .init(found: false, imdbID: "tt1"), at: t0))
        XCTAssertEqual(store.films[0].status, .missing)
        XCTAssertEqual(store.films[0].imdbID, "tt1")
        XCTAssertTrue(try store.record(dune.id, .init(found: true, imdbID: "tt1"), at: t0 + 6 * hour))
        XCTAssertEqual(store.films[0].status, .available)
        store = FavouritesStore(directory: dir)
        XCTAssertFalse(try store.record(dune.id, .init(found: false, imdbID: nil), at: t0 + 12 * hour))
        XCTAssertFalse(try store.record(dune.id, .init(found: true, imdbID: nil), at: t0 + 18 * hour), "újraindítás után sem szól még egyszer")
    }

    func testNoNotificationIfAlreadyThereOrSeen() throws {
        var store = FavouritesStore(directory: dir)
        try store.toggle(dune)
        XCTAssertFalse(try store.record(dune.id, .init(found: true, imdbID: nil), at: t0))
        XCTAssertEqual(store.films[0].status, .available)
        try store.toggle(dark)
        XCTAssertFalse(try store.record(dark.id, .init(found: false, imdbID: nil), at: t0))
        try store.markSeen(dark.id, at: t0)
        XCTAssertFalse(try store.record(dark.id, .init(found: true, imdbID: nil), at: t0))
    }

    // MARK: Ütemezés

    private func saved(_ n: Int, missingSince date: Date?) -> SavedFilm {
        var f = SavedFilm(TMDB.Film(number: n, series: false, title: "F\(n)", originalTitle: "", year: 2026))
        if let date { _ = f.record(found: false, at: date) }
        return f
    }

    func testSchedule() {
        let w = FilmWatcher()
        var there = saved(4, missingSince: t0)
        _ = there.record(found: true, at: t0)
        let films = [saved(1, missingSince: t0), saved(2, missingSince: t0 - hour), there]
        XCTAssertNil(w.due(films, watching: true, now: t0 + hour), "újraindításkor sem ellenőriz újra")
        XCTAssertEqual(w.next(films, watching: true, now: t0), t0 + 5 * hour)
        XCTAssertEqual(w.due(films, watching: true, now: t0 + 5 * hour)?.id, "movie:2")
        XCTAssertEqual(w.due(films, watching: true, now: t0 + 100 * hour)?.id, "movie:2", "alvás után a legrégebbi jön")
        XCTAssertNil(w.due(films, watching: false, now: t0 + 100 * hour))
        XCTAssertEqual(w.due(films + [saved(3, missingSince: nil)], watching: false, now: t0)?.id, "movie:3", "az első állapot kikapcsolva is kell")
        XCTAssertNil(w.next([there], watching: true, now: t0))
        XCTAssertNotNil(w.due([saved(5, missingSince: t0 + 1000 * hour)], watching: true, now: t0), "visszaállított óra")
    }

    /// Indításkor üres figyelővel, a lemezről olvasott állapotból dönt.
    func testLaunchCheckNotifiesAboutWhatAppearedMeanwhile() throws {
        var store = FavouritesStore(directory: dir)
        try store.toggle(dune)
        _ = try store.record(dune.id, .init(found: false, imdbID: "tt1"), at: t0)

        store = FavouritesStore(directory: dir)
        XCTAssertNil(FilmWatcher().due(store.films, watching: true, now: t0 + 6 * hour - 1), "6 órán belüli újraindítás")
        XCTAssertEqual(FilmWatcher().due(store.films, watching: true, now: t0 + 6 * hour)?.id, dune.id)
        XCTAssertTrue(try store.record(dune.id, .init(found: true, imdbID: "tt1"), at: t0 + 30 * hour))
        XCTAssertNil(FilmWatcher().due(FavouritesStore(directory: dir).films, watching: true, now: t0 + 100 * hour), "ami fent van, azt nem nézi többet")
    }

    func testBackoff() {
        var w = FilmWatcher()
        let films = [saved(1, missingSince: nil), saved(2, missingSince: nil)]
        w.failed(now: t0)
        XCTAssertNil(w.due(films, watching: true, now: t0 + 299))
        XCTAssertNotNil(w.due(films, watching: true, now: t0 + 300))
        w.failed(now: t0)
        XCTAssertEqual(w.next(films, watching: true, now: t0), t0 + 600)
        for _ in 0..<20 { w.failed(now: t0) }
        XCTAssertEqual(w.next(films, watching: true, now: t0), t0 + 6 * hour)
        w.reset()
        XCTAssertEqual(w.due(films, watching: true, now: t0)?.id, "movie:1")
        w.postpone("movie:1", now: t0)
        XCTAssertEqual(w.due(films, watching: true, now: t0)?.id, "movie:2", "a halasztás csak egy filmre szól")
        XCTAssertEqual(w.due([films[0]], watching: true, now: t0 + 1800)?.id, "movie:1")
    }

    // MARK: Ellenőrzés

    private func check(_ f: TMDB.Film, settings: CategorySettings = .init(), id: Result<String?, Error> = .success("tt1"),
                       _ search: @escaping (Query) throws -> [Torrent]) async throws -> (FilmCheck.Result?, queries: [Query], pauses: Int) {
        var queries: [Query] = [], pauses = 0
        let r = try await FilmCheck.run(SavedFilm(f), settings: settings, imdbID: { _ in try id.get() },
                                        search: { queries.append($0); return try search($0) }, pause: { pauses += 1 })
        return (r, queries, pauses)
    }

    func testCheckOnlyAcceptsTheRightFilm() async throws {
        let byID = try await check(dune) { _ in [self.release("Barmi.2020.720p-X", imdb: "tt1")] }
        XCTAssertEqual(byID.0, .init(found: true, imdbID: "tt1"))
        XCTAssertEqual(byID.queries.count, 1)

        // Ha az oldal az azonosítót figyelmen kívül hagyná, idegen találat ne számítson.
        let wrong = try await check(dune) { _ in [
            self.release("Mas.Film.2026.720p-X"), self.release("Mas.Film.2026.720p-X", imdb: "tt2"),
            self.release("Dune.Part.Three.720p-X", imdb: "tt2"), self.release("Dune.Part.Three.1999.720p-X"),
        ] }
        XCTAssertEqual(wrong.0, .init(found: false, imdbID: "tt1"))
        XCTAssertEqual(wrong.queries.map(\.field), [.imdb, .name, .name])
        XCTAssertEqual(wrong.pauses, 2, "minden kérés között szünet van")

        let byTitle = try await check(dune) { q in q.field == .name ? [self.release("Dune.Part.Three.2026.1080p.WEB-X")] : [] }
        XCTAssertEqual(byTitle.0?.found, true)
        let noYear = try await check(dune) { q in q.field == .name ? [self.release("Dune.Part.Three.1080p.WEB-X")] : [] }
        XCTAssertEqual(noYear.0?.found, false)
    }

    func testSeries() async throws {
        let any = try await check(dark) { _ in [self.release("Dark.S02E03.720p-X", imdb: "tt1", type: "hdser")] }
        XCTAssertEqual(any.0?.found, true, "bármelyik rész számít")
        let sameName = try await check(dark) { q in q.field == .name ? [self.release("Dark.S01.720p-X", type: "hdser")] : [] }
        XCTAssertEqual(sameName.0?.found, false, "év és azonosító nélkül lehet másik sorozat")
    }

    func testErrorsAreNotRecorded() async throws {
        for error in [NCoreError.notLoggedIn, .badStatus(503), .unexpectedPage] {
            do { _ = try await check(dune) { _ in throw error }; XCTFail() } catch { XCTAssertNotNil(error as? NCoreError) }
        }
        let undecided = try await check(dune, id: .failure(TMDBError.failed)) { _ in [] }
        XCTAssertNil(undecided.0, "azonosító híján nem jelenti ki, hogy nincs fent")
        let foundAnyway = try await check(dune, id: .failure(TMDBError.noKey)) { _ in [self.release("Dune.Part.Three.2026.720p-X")] }
        XCTAssertEqual(foundAnyway.0, .init(found: true, imdbID: nil))
    }

    func testHiddenCategories() async throws {
        var c = CategorySettings()
        c.setVisible(false, "hd")
        let some = try await check(dune, settings: c) { _ in [] }
        XCTAssertTrue(some.queries.allSatisfy { !$0.types.contains("hd") && $0.types.count == Category.videoTypes.count - 1 })
        Category.videoTypes.forEach { c.setVisible(false, $0) }
        let none = try await check(dune, settings: c) { _ in [] }
        XCTAssertNil(none.0)
        XCTAssertTrue(none.queries.isEmpty)
    }
}
