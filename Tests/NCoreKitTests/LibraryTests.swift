import Compression
import XCTest
@testable import NCoreKit

final class LibraryTests: XCTestCase {
    private var dir: URL!
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private func torrent(_ id: String, _ title: String, _ alt: String = "", type: String = "hd", imdb: String? = nil) -> Torrent {
        var t = Torrent(id: id, title: title, altTitle: alt, type: type)
        t.imdbID = imdb
        t.derive()
        return t
    }

    // MARK: Sorok és NFO

    func testRowIMDb() throws {
        func row(_ also: String) throws -> Torrent {
            try XCTUnwrap(Parser.search("""
            <div class="box_torrent"><div class="torrent_txt"><a href="torrents.php?action=details&id=7" title="A.2010.720p-X">A</a>
            <div class="torrent_txt_also"><div class="siterank">\(also)</div></div></div></div>
            """).torrents.first)
        }
        let t = try row(#"<span title="Eredet">Eredet</span> <a class="infolink" href="https://dereferer.me/?http://hungarian.imdb.com/title/tt1375666/"><b>[</b>imdb: 8.8<b>]</b></a>"#)
        XCTAssertEqual(t.imdbID, "tt1375666")
        XCTAssertEqual(t.siteScore, 8.8)
        XCTAssertEqual(t.altTitle, "Eredet")
        let ten = try row(#"<a class="infolink" href="https://www.imdb.com/title/tt10872600/">[imdb: 0]</a>"#)
        XCTAssertEqual(ten.imdbID, "tt10872600")
        XCTAssertNil(ten.siteScore)
        let none = try row("")
        XCTAssertNil(none.imdbID)
        XCTAssertNil(none.siteScore)
        XCTAssertEqual(Parser.score(in: "[imdb: 10]"), 10)
        XCTAssertNil(Parser.score(in: "[imdb: -]"))
    }

    func testDetailsExtras() throws {
        let d = try Parser.details("""
        <div class="torrent_reszletek_cim">A</div><div class="dd"><a onclick="getNfo('nfocontent', '2020267', 1);">Mutat</a></div>
        <table><tr><td class="inforbar_txt"><table><tr><td>IMDb link:</td><td><a href="https://none.st/?q=https://imdb.com/title/tt1375666/">x</a></td></tr></table></td></tr></table>
        """)
        XCTAssertTrue(d.hasNFO)
        XCTAssertEqual(d.imdbID, "tt1375666")
        XCTAssertFalse(try Parser.details(#"<div class="torrent_reszletek_cim">A</div>"#).hasNFO)
        XCTAssertThrowsError(try Parser.details(#"<div id="infosav"></div>"#)) { XCTAssertEqual($0 as? NCoreError, .torrentMissing) }
        XCTAssertThrowsError(try Parser.details("<p>x</p>")) { XCTAssertEqual($0 as? NCoreError, .unexpectedPage) }
    }

    func testNFO() throws {
        XCTAssertEqual(try Parser.nfo(Data("<div><pre>\n  ▄▄  A &amp; B\r\n    C </pre></div>".utf8)), "  ▄▄  A & B\n    C")
        XCTAssertEqual(try Parser.nfo(Data("<div>A&nbsp; B<br />\n  C<br>D</div>".utf8)), "A  B\n  C\nD")
        XCTAssertEqual(try Parser.nfo(Data("  x\n y".utf8)), "  x\n y")
        XCTAssertEqual(try Parser.nfo(Data([0xDC, 0xDB, 0x20, 0x41, 0xB3])), "▄█ A│")
        XCTAssertThrowsError(try Parser.nfo(Data("<div> </div>".utf8))) { XCTAssertEqual($0 as? NCoreError, .noNFO) }
    }

    // MARK: Összevonás és további kiadások

    func testSeasons() {
        XCTAssertEqual(ReleaseInfo.seasons(in: "Dark.S02E05.720p"), 2...2)
        XCTAssertEqual(ReleaseInfo.seasons(in: "Dark.S01-S03.720p"), 1...3)
        XCTAssertNil(ReleaseInfo.seasons(in: "Dune.2021.720p"))
    }

    func testTiles() {
        let list = [
            torrent("1", "Dune.2021.720p-X", "Dűne", imdb: "tt1160419"),
            torrent("2", "Dark.S01.720p-X", "Sötétség", type: "hdser", imdb: "tt5753856"),
            torrent("3", "Dune.2021.2160p-Y", imdb: "tt1160419"),
            torrent("4", "Dark.S02.720p-X", type: "hdser", imdb: "tt5753856"),
            torrent("5", "Film.2020.720p-X"), torrent("6", "Film 2020 1080p remux"),
            torrent("7", "Film.2019.720p-X"),
            torrent("8", "Cím 720p"), torrent("9", "Cím 1080p"),
            torrent("10", "Album-2020-X", type: "mp3"), torrent("11", "Album-2020-X", type: "mp3"),
            torrent("12", "Dark.S01.1080p-Y", type: "hdser_hun", imdb: "tt5753856"),
        ]
        XCTAssertEqual(Grouping.tiles(list).map { $0.torrents.map(\.id) },
                       [["1", "3"], ["2", "12"], ["4"], ["5", "6"], ["7"], ["8"], ["9"], ["10"], ["11"]])
    }

    func testReleaseSearch() throws {
        let byID = try XCTUnwrap(ReleaseSearch(for: torrent("2", "Dark.S01.720p-X", type: "hdser", imdb: "tt5753856")))
        XCTAssertTrue(byID.query.url(page: 1).absoluteString.contains("mire=tt5753856&miben=imdb"))
        XCTAssertTrue(byID.matches(torrent("a", "Dark.S01.1080p-Y", type: "hdser", imdb: "tt5753856")))
        XCTAssertTrue(byID.matches(torrent("b", "Dark.S01-S03.1080p-Y", type: "hdser", imdb: "tt5753856")))
        XCTAssertFalse(byID.matches(torrent("c", "Dark.S02.1080p-Y", type: "hdser", imdb: "tt5753856")))

        let byTitle = try XCTUnwrap(ReleaseSearch(for: torrent("1", "Dune.Part.Two.2024.720p-X", "Dűne: Második rész")))
        XCTAssertEqual(byTitle.query.text, "Dune Part Two 2024")
        XCTAssertEqual(byTitle.query.field, .name)
        XCTAssertTrue(byTitle.matches(torrent("d", "Dune.Part.Two.2024.2160p-Y")))
        XCTAssertFalse(byTitle.matches(torrent("e", "Dune.Part.Two.1984.2160p-Y")))

        let noYear = try XCTUnwrap(ReleaseSearch(for: torrent("1", "Eredeti cím 1080p")))
        XCTAssertTrue(noYear.matches(torrent("f", "Eredeti cim 720p remux")))
        XCTAssertFalse(noYear.matches(torrent("g", "Eredeti cím 2 720p")))
        XCTAssertEqual(ReleaseSearch(for: torrent("1", "Cím 1080p"), imdbID: "tt0000001")?.query.text, "tt0000001")
        XCTAssertNil(ReleaseSearch(for: torrent("1", "Album", type: "mp3")))
    }

    func testXXXIsNeverLookedUp() {
        let group = Category.groups.last
        XCTAssertEqual(group?.name, "XXX")
        XCTAssertEqual(group?.types, ["xxx_xvid", "xxx_dvd", "xxx_hd", "xxx_imageset"])
        for type in group?.types ?? [] {
            let t = torrent("1", "Valami.2020.720p-X", type: type, imdb: "tt0000001")
            XCTAssertFalse(t.isVideo)
            XCTAssertNil(TMDB.TitleSearch(t))
            XCTAssertNil(ReleaseSearch(for: t))
        }
    }

    func testOtherTitle() {
        XCTAssertEqual(torrent("1", "Harcban élve BD25", "Homefront").otherTitle, "Homefront")
        XCTAssertNil(torrent("1", "Dune.2021.720p-X", "Dűne").otherTitle)
        XCTAssertNil(torrent("1", "Harcban élve BD25").otherTitle)
        XCTAssertEqual(Grouping.tiles([torrent("1", "Harcban élve BD25", "Homefront")])[0].first.readableTitle, "Harcban élve")
    }

    // MARK: Pontszámok

    func testRatings() throws {
        let tsv = dir.appendingPathComponent("r.tsv"), bin = dir.appendingPathComponent("r.bin")
        try Data("tconst\taverageRating\tnumVotes\ntt10872600\t8.2\t5\ntt0000001\t5.7\t2\ntt0000009\t0.0\t0\ntt0000005\t10\t1\ntt0000006\t9.0\t1".utf8).write(to: tsv)
        try Ratings.build(from: tsv, to: bin, minimum: 1)
        let r = try XCTUnwrap(Ratings(file: bin))
        XCTAssertEqual(r.count, 4)
        XCTAssertEqual(r.score("tt0000001"), 5.7)
        XCTAssertEqual(r.score("tt10872600"), 8.2)
        XCTAssertEqual(r.score("tt0000005"), 10)
        XCTAssertEqual(r.score("tt0000006"), 9)
        for id in ["tt0000009", "tt0000002", "tt99999999", "nm0000001", ""] { XCTAssertNil(r.score(id)) }

        // Hibás letöltés után a régi adat marad.
        try Data("<html>hiba</html>".utf8).write(to: tsv)
        XCTAssertThrowsError(try Ratings.build(from: tsv, to: bin, minimum: 1))
        XCTAssertEqual(Ratings(file: bin)?.count, 4)
        try Data("szemét".utf8).write(to: bin)
        XCTAssertNil(Ratings(file: bin))
    }

    func testGzip() throws {
        let text = Data(String(repeating: "tt0000001\t5.7\t2\n", count: 5000).utf8), plain = dir.appendingPathComponent("a")
        try text.write(to: plain)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
        p.arguments = [plain.path]
        try p.run(); p.waitUntilExit()
        let gz = try Data(contentsOf: plain.appendingPathExtension("gz"))
        XCTAssertEqual(try Ratings.gunzip(gz), text)
        XCTAssertThrowsError(try Ratings.gunzip(gz.prefix(gz.count / 2)))
    }

    // MARK: Kedvencek

    func testFavourites() throws {
        var store = FavouritesStore(directory: dir.appendingPathComponent("új"))
        XCTAssertTrue(store.torrents.isEmpty)
        try store.toggle(torrent("1", "Dune.2021.720p-X", "Dűne", imdb: "tt1160419"))
        try store.toggle(torrent("2", "Film.2020.720p-X"))
        let again = FavouritesStore(directory: dir.appendingPathComponent("új"))
        XCTAssertEqual(again.torrents, store.torrents)
        XCTAssertEqual(again.torrents.map(\.id), ["2", "1"])
        XCTAssertEqual(again.torrents[1].readableTitle, "Dűne")
        XCTAssertEqual(again.torrents[1].releaseYear, 2021)
        try store.toggle(store.torrents[0])
        XCTAssertFalse(store.contains("2"))
    }

    func testBrokenFavouritesAreKept() throws {
        let file = dir.appendingPathComponent("kedvencek.json"), broken = Data("{ nem json".utf8)
        try broken.write(to: file)
        var store = FavouritesStore(directory: dir)
        let backup = try XCTUnwrap(store.backup)
        XCTAssertEqual(try Data(contentsOf: backup), broken)
        try store.toggle(torrent("1", "A"))
        XCTAssertEqual(try Data(contentsOf: backup), broken)

        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        var locked = FavouritesStore(directory: dir)
        XCTAssertTrue(locked.blocked)
        XCTAssertThrowsError(try locked.toggle(torrent("2", "B")))
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        XCTAssertEqual(FavouritesStore(directory: dir).torrents.map(\.id), ["1"])
    }

    // MARK: TMDB

    func testTMDBRequests() throws {
        let v3 = TMDB.find("tt1160419", hungarian: true, key: "abc123")
        XCTAssertEqual(v3.url?.absoluteString, "https://api.themoviedb.org/3/find/tt1160419?external_source=imdb_id&language=hu-HU&api_key=abc123")
        XCTAssertNil(v3.value(forHTTPHeaderField: "Authorization"))
        let v4 = TMDB.find("tt1160419", hungarian: false, key: "aaa.bbb.ccc")
        XCTAssertEqual(v4.url?.absoluteString, "https://api.themoviedb.org/3/find/tt1160419?external_source=imdb_id")
        XCTAssertEqual(v4.value(forHTTPHeaderField: "Authorization"), "Bearer aaa.bbb.ccc")
    }

    func testTMDBChoice() throws {
        let find = try TMDB.parseFind(Data(#"{"movie_results":[],"tv_results":[{"name":"Sötétség","poster_path":"/p.jpg","overview":" Leírás "}]}"#.utf8))
        XCTAssertEqual(find, TMDB.Info(poster: "/p.jpg", overview: "Leírás"))
        XCTAssertTrue(try TMDB.parseFind(Data(#"{"movie_results":[],"tv_results":[]}"#.utf8)).isEmpty)
        XCTAssertNil(try TMDB.parseFind(Data(#"{"movie_results":[{"overview":""}]}"#.utf8)).overview)

        let s = try XCTUnwrap(TMDB.TitleSearch(torrent("1", "Dune.2021.720p-X", "Dűne")))
        func search(_ json: String) throws -> String? { try TMDB.parseSearch(Data("{\"results\":[\(json)]}".utf8), for: s).poster }
        XCTAssertEqual(try search(#"{"title":"Dune World","release_date":"2021-01-01","poster_path":"/a"},{"title":"Dűne","release_date":"2021-10-21","poster_path":"/b"}"#), "/b")
        XCTAssertNil(try search(#"{"title":"Dűne","release_date":"1984-12-14","poster_path":"/c"}"#))
        XCTAssertNil(TMDB.TitleSearch(torrent("1", "Cím 1080p")))
    }

    func testTMDBClientCachesHitsAndMisses() async throws {
        let calls = Counter(), file = dir.appendingPathComponent("tmdb.json")
        let transport: TMDBClient.Transport = { r in
            _ = await calls.add(r.url!.path)
            if r.url!.path.hasSuffix("tt0000009") { throw URLError(.timedOut) }
            return (Data(r.url!.path.hasSuffix("tt0000001") ? #"{"movie_results":[{"poster_path":"/p","overview":"L"}]}"#.utf8 : "{}".utf8), 200)
        }
        let client = TMDBClient(file: file, transport: transport)
        do { _ = try await client.info(imdbID: "tt0000001"); XCTFail() } catch { XCTAssertEqual(error as? TMDBError, .noKey) }
        await client.setKey("k")
        async let a = client.info(imdbID: "tt0000001"), b = client.info(imdbID: "tt0000001")
        let (x, y) = try await (a, b)
        XCTAssertEqual(x, y)
        var n = await calls.count
        XCTAssertEqual(n, 1, "a borító és a leírás egy kérésből jön")
        _ = try await client.info(imdbID: "tt0000002")
        let second = TMDBClient(file: file, transport: transport)
        await second.setKey("k")
        let miss = try await second.info(imdbID: "tt0000002")
        XCTAssertTrue(miss.isEmpty)
        n = await calls.count
        XCTAssertEqual(n, 3, "a hiányt is megjegyzi")
        for _ in 0..<2 { do { _ = try await client.info(imdbID: "tt0000009"); XCTFail() } catch {} }
        n = await calls.count
        XCTAssertEqual(n, 5, "a hibát nem jegyzi meg")
    }

    // MARK: Képek

    private static let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")!
    private actor Counter {
        var items: [String] = []
        var count: Int { items.count }
        func add(_ s: String) -> Int { items.append(s); return items.count }
    }

    func testImageRetryAndCache() async throws {
        let url = URL(string: "https://e.com/a.png")!, calls = Counter(), images = dir.appendingPathComponent("k")
        let flaky = ImageLoader(directory: images, delays: [0, 0]) { u in
            switch await calls.add(u.absoluteString) {
            case 1: throw URLError(.timedOut)
            case 2: return (Data("<html>".utf8), 200)
            default: return (Self.png, 200)
            }
        }
        _ = try await flaky.image(url)
        _ = try await flaky.image(url)
        var n = await calls.count
        XCTAssertEqual(n, 3)
        let offline = ImageLoader(directory: images, delays: []) { _ in throw URLError(.notConnectedToInternet) }
        _ = try await offline.image(url)
        n = await calls.count
        XCTAssertEqual(n, 3)
    }

    func testImageFailures() async throws {
        let calls = Counter(), url = URL(string: "https://e.com/x.png")!
        let gone = ImageLoader(directory: dir, delays: [0, 0]) { u in _ = await calls.add(u.absoluteString); return (Data(), 404) }
        for _ in 0..<2 { do { _ = try await gone.image(url); XCTFail() } catch { XCTAssertEqual(error as? ImageError, .missing) } }
        var n = await calls.count
        XCTAssertEqual(n, 1, "404 után nincs újrapróbálás")
        _ = try? await gone.image(url, retryFailed: true)
        n = await calls.count
        XCTAssertEqual(n, 2, "a kattintás viszont újra kéri")
    }

    func testImageCandidates() {
        func c(_ s: String) -> [String] { ImageLoader.candidates(URL(string: s)!).map(\.absoluteString) }
        XCTAssertEqual(c("https://e.com/a"), ["https://e.com/a"])
        XCTAssertEqual(c("http://e.com/a"), ["https://e.com/a", "http://e.com/a"])
        XCTAssertEqual(c("http://static.ncore.pro/a"), ["https://static.ncore.pro/a"])
    }

    /// Más méret a letöltött fájlból készül, új kérés nélkül; a memória csak a kért méretet tartja.
    func testImageSizes() async throws {
        let context = CGContext(data: nil, width: 800, height: 1200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let big = NSMutableData(), out = CGImageDestinationCreateWithData(big, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(out, context.makeImage()!, nil)
        XCTAssertTrue(CGImageDestinationFinalize(out))
        let data = big as Data, calls = Counter(), url = URL(string: "https://e.com/big.png")!
        let loader = ImageLoader(directory: dir) { u in _ = await calls.add(u.absoluteString); return (data, 200) }
        async let a = loader.image(url, pixels: 256)
        async let b = loader.image(url, pixels: 768)
        let (small, large) = try await (a, b)
        XCTAssertEqual([small.height, large.height], [256, 768])
        let full = try await loader.image(url, pixels: 2048)
        XCTAssertEqual(full.height, 1200, "nem nagyít a forrás fölé")
        XCTAssertNotNil(loader.memory.image(url, pixels: 1536))
        XCTAssertNil(loader.memory.image(url, pixels: 256), "kicsinyítéskor nem marad meg a nagy kép")
        let again = try await loader.image(url, pixels: 256)
        XCTAssertEqual(again.height, 256)
        let n = await calls.count
        XCTAssertEqual(n, 1)
        XCTAssertEqual([1, 256, 257, 1500, 9000].map(ImageLoader.bucket), [256, 256, 384, 1536, 2048])
    }
    func testPosterSizes() {
        let info = TMDB.Info(poster: "/p.jpg")
        XCTAssertEqual(info.posterURLs(pixels: 512).map(\.absoluteString), ["https://image.tmdb.org/t/p/w500/p.jpg"])
        XCTAssertEqual(info.posterURLs(pixels: 2048).first?.absoluteString, "https://image.tmdb.org/t/p/original/p.jpg")
        XCTAssertEqual(TMDB.Info().posterURLs(pixels: 512), [])
    }
    func testImageTrim() async throws {
        for i in 0..<10 {
            let f = dir.appendingPathComponent("\(i)")
            try Data(count: 100).write(to: f)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(i))], ofItemAtPath: f.path)
        }
        await ImageLoader(directory: dir, limit: 500) { _ in (Data(), 404) }.trim()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted(), ["6", "7", "8", "9"])
    }
}
