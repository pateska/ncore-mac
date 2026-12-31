import XCTest
@testable import NCoreKit

/// Kitalált válaszokkal és archívumokkal; a SubDL-hez semmi sem megy ki.
final class SubtitleTests: XCTestCase {
    private func query(_ title: String, _ type: String = "hd_hun", imdb: String? = "tt0000001") -> SubtitleQuery? {
        var t = Torrent(id: "1")
        t.title = title
        t.type = type
        return SubtitleQuery(t, imdbID: imdb)
    }

    private actor Log {
        var requests: [URLRequest] = []
        func add(_ r: URLRequest) { requests.append(r) }
    }

    private func client(_ log: Log = Log(), _ answer: @escaping @Sendable (URLRequest) throws -> (String, Int)) async -> SubDLClient {
        let c = SubDLClient { r in
            await log.add(r)
            let (text, status) = try answer(r)
            return (Data(text.utf8), status)
        }
        await c.setKey("titok")
        return c
    }

    // MARK: Keresés

    func testQueryOnlyForFilmsAndSeriesWithID() {
        XCTAssertNotNil(query("Film.2020.1080p-X"))
        XCTAssertNil(query("Film.2020.1080p-X", imdb: nil))
        XCTAssertNil(query("Film.2020.1080p-X", imdb: "tt1/../x"))
        for type in ["xxx_hd", "xxx_xvid", "mp3_hun", "iso"] { XCTAssertNil(query("Film.2020.1080p-X", type), type) }
    }

    func testEpisodes() {
        XCTAssertEqual(ReleaseInfo.episodes(in: "Dark.S02E05.720p-X"), 5...5)
        XCTAssertEqual(ReleaseInfo.episodes(in: "Dark.S02E05E06.720p-X"), 5...6)
        XCTAssertNil(ReleaseInfo.episodes(in: "Dark.S02.720p-X"))
        XCTAssertNil(ReleaseInfo.episodes(in: "Film.2020.720p-X"))
    }

    func testAttempts() {
        func text(_ q: SubtitleQuery?) -> [String] { q!.attempts.map { $0.map { "\($0.0)=\($0.1)" }.joined(separator: "&") } }
        XCTAssertEqual(text(query("Film.2020.1080p-X")), [""])
        XCTAssertEqual(text(query("Dark.S02E05.720p-X", "hdser")), ["season=2&episode=5", "season=2&full_season=1"])
        XCTAssertEqual(text(query("Dark.S02.720p-X", "hdser")), ["season=2&full_season=1", "season=2"])
        XCTAssertEqual(text(query("Dark.S01-S03.720p-X", "hdser")), ["full_season=1"])
    }

    func testRequestsKeepTheKeyOutOfAddresses() async throws {
        let log = Log()
        let c = await client(log) { r in
            r.url!.path.hasSuffix("search") ? (#"{"subtitles":[{"release_name":"Film.2020.1080p.WEB.H264-X","n_id":"n1","url":"/subtitle/n1.zip","language":"EN"}]}"#, 200)
                : (#"{"request_id":"j1","job":{"status":"queued"}}"#, 202)
        }
        let items = try await c.search(query("Film.2020.1080p.WEB.H264-X")!)
        XCTAssertEqual(items.count, 1)
        _ = try await c.download(items[0])
        _ = try await c.startTranslation(of: items[0])
        _ = try await c.quota()
        for r in await log.requests {
            XCTAssertFalse(r.url!.absoluteString.contains("titok"))
            XCTAssertEqual(r.value(forHTTPHeaderField: "X-API-Key"), "titok")
            XCTAssertTrue(SubDL.isOwn(r.url))
        }
        let languages = await log.requests.prefix(2).map { URLComponents(url: $0.url!, resolvingAgainstBaseURL: false)!.queryItems!.first { $0.name == "languages" }!.value }
        XCTAssertEqual(languages, ["HU,HU_EN", "EN"])
        let post = await log.requests.first { $0.httpMethod == "POST" }
        XCTAssertEqual(post?.httpBody.map { String(decoding: $0, as: UTF8.self) }, #"{"n_id":"n1","target_language":"HU"}"#)
    }

    func testRedirectsDropTheKeyElsewhere() {
        func to(_ s: String) -> URLRequest? { SubDL.redirected(SubDL.request(URL(string: s)!, key: "titok")) }
        XCTAssertEqual(to("https://dl.subdl.com/a")?.value(forHTTPHeaderField: "X-API-Key"), "titok")
        for s in ["https://cdn.example.com/a", "https://subdl.com.example.com/a", "https://evilsubdl.com/a"] {
            XCTAssertNotNil(to(s))
            XCTAssertNil(to(s)?.value(forHTTPHeaderField: "X-API-Key"), s)
            XCTAssertNil(to(s)?.value(forHTTPHeaderField: "Authorization"), s)
        }
        XCTAssertNil(to("http://dl.subdl.com/a"), "titkosítatlan címre nem megy tovább")
    }

    /// Az új és a régi felület mezőneveit is érti.
    func testParseTolerantly() throws {
        let q = query("Film.2020.1080p.BluRay.x264-GRP")!
        let items = try SubDL.parseSearch(Data("""
        {"status":true,"results":[],"subtitles":[
          {"release_name":"Film.2020.1080p.BluRay.x264-GRP","name":"a.zip","url":"/subtitle/11-22.zip","hi":1,"lang":"hungarian"},
          {"release_name":"B","url":"https://dl.subdl.com/subtitle/33-44.zip","n_id":"n2","language":"HU","hi":false,"releases":["Film.2020.720p.BluRay-Y",{"release_name":"C"}]},
          {"release_name":"Nyelv nélkül","n_id":5},
          {"release_name":"Más nyelv","n_id":"n4","language":"EN"},
          {"release_name":"Idegen cím","url":"https://example.com/subtitle/1.zip"},
          {"release_name":"Rossz azonosító","n_id":"../../me"},
          {"n_id":"n7"}, {}
        ]}
        """.utf8), q, .hungarian)
        XCTAssertEqual(items.map(\.nID), ["11-22", "n2", "5"])
        XCTAssertTrue(items[0].hearingImpaired)
        XCTAssertTrue(items[0].isGood)
        XCTAssertFalse(items[1].hearingImpaired)
        XCTAssertGreaterThan(items[1].score, 0, "a kiadások listája is számít")
        XCTAssertNil(items[2].url)
        for empty in [#"{"status":false,"error":"can't find movie or tv"}"#, #"{"status":true,"subtitles":[]}"#, #"{"subtitles":null}"#] {
            XCTAssertEqual(try SubDL.parseSearch(Data(empty.utf8), q, .hungarian), [])
        }
        for bad in ["<html>", "[]", "{}"] { XCTAssertThrowsError(try SubDL.parseSearch(Data(bad.utf8), q, .hungarian)) }
    }

    func testEpisodeIsPickedFromSeasonPack() async throws {
        let pack = """
        {"subtitles":[{"release_name":"Dark.S02.1080p.WEB-X","n_id":"p","url":"/subtitle/p.zip","season":2,"episode":0,"full_season":true,"unpack_files":[
          {"file_n_id":"f4","name":"Dark.S02E04.srt","season":2,"episode":4,"url":"/subtitle/p/f4"},
          {"file_n_id":"f5","name":"Dark.S02E05.srt","season":2,"episode":5,"url":"/subtitle/p/f5"}]},
          {"release_name":"Dark.S01.1080p.WEB-X","n_id":"o","season":1,"full_season":true}]}
        """
        let log = Log()
        let c = await client(log) { r in
            let q = r.url!.query!
            return (q.contains("languages=HU") && q.contains("full_season=1") ? pack : #"{"subtitles":[]}"#, 200)
        }
        let one = try await c.search(query("Dark.S02E05.1080p.WEB.H264-X", "hdser")!)
        XCTAssertEqual(one.map(\.fileID), ["f5"])
        XCTAssertEqual(one[0].url?.absoluteString, "https://dl.subdl.com/subtitle/p/f5")
        XCTAssertEqual(one[0].fileName, "Dark.S02E05.srt")
        XCTAssertFalse(one[0].fullSeason)
        let count = await log.requests.count
        XCTAssertEqual(count, 4, "nyelvenként legfeljebb két kérés")
        let none = try await c.search(query("Dark.S02E09.1080p.WEB.H264-X", "hdser")!)
        XCTAssertEqual(none, [], "másik rész felirata nem jelenhet meg")
        let season = try await c.search(query("Dark.S02.1080p.WEB.H264-X", "hdser")!)
        XCTAssertEqual(season.map(\.id), ["p"])
        XCTAssertTrue(season[0].fullSeason)
        XCTAssertFalse(season[0].isTranslatable)
    }

    func testHungarianFirstThenBestMatch() async throws {
        let c = await client { r in
            func row(_ n: String, _ id: String) -> String { #"{"release_name":"\#(n)","n_id":"\#(id)"}"# }
            return r.url!.query!.contains("languages=HU")
                ? (#"{"subtitles":[\#(row("Film.2020.BluRay.x264-Y", "h1")),\#(row("Film.2020.1080p.WEB.H264-X", "h2"))]}"#, 200)
                : (#"{"subtitles":[\#(row("Film", "e1")),\#(row("Film.2020.WEB-DL-Z", "e2"))]}"#, 200)
        }
        let items = try await c.search(query("Film.2020.1080p.WEB.H264-X")!)
        XCTAssertEqual(items.map(\.nID), ["h2", "h1", "e2", "e1"])
        XCTAssertEqual(items.map(\.isGood), [true, false, false, false])
    }

    // MARK: Egyezés

    func testMatchScores() {
        let r = "Film.2020.1080p.AMZN.WEB-DL.DDP5.1.H.264-GRP"
        func s(_ c: String, _ r: String = r) -> Int { SubtitleMatch.score(release: r, candidates: [c]) }
        XCTAssertGreaterThanOrEqual(s("Film.2020.1080p.AMZN.WEB-DL.DDP5.1.H.264-GRP.srt"), SubtitleMatch.good)
        XCTAssertGreaterThanOrEqual(s("Film.2020.720p.AMZN.WEBRip.x264-OTHER"), SubtitleMatch.good, "azonos szolgáltatás és forrás")
        XCTAssertLessThan(s("Film.2020.1080p.NF.WEB-DL.x264-OTHER"), SubtitleMatch.good)
        XCTAssertLessThan(s("Film.2020.1080p.BluRay.x264-GRP"), SubtitleMatch.good, "azonos csapat más forrása máshogy időzíthető")
        XCTAssertLessThan(s("Film.2020.1080p.BluRay.x264-OTHER"), s("Film"))
        XCTAssertLessThan(s("Film.2020.EXTENDED.1080p.AMZN.WEB-DL-GRP"), SubtitleMatch.good, "más változat")
        XCTAssertGreaterThanOrEqual(s("Film.2020.EXTENDED.1080p.BluRay-GRP", "Film.2020.Extended.2160p.BluRay-GRP"), SubtitleMatch.good)
        XCTAssertLessThan(s("Dark.S02E04.1080p.WEB-X", "Dark.S02E05.1080p.WEB-X"), 0)
        XCTAssertLessThan(s("Dark.S01.1080p.WEB-X", "Dark.S02E05.1080p.WEB-X"), 0)
        XCTAssertGreaterThanOrEqual(s("Dark.S02.1080p.WEB-X", "Dark.S02E05.1080p.WEB-X"), SubtitleMatch.good)
        XCTAssertEqual(SubtitleMatch.score(release: r, candidates: ["Film", r]), s(r), "a legjobb név számít")
        XCTAssertEqual(ReleaseInfo.group(of: r), "GRP")
        XCTAssertNil(ReleaseInfo.group(of: "Film.2020.1080p.WEB-DL"))
    }

    // MARK: Hibák, keret, feladat

    func testFailures() {
        func f(_ status: Int, _ s: String = "") -> SubDLError { SubDL.failure(status, Data(s.utf8)) }
        XCTAssertEqual(f(401, #"{"error":{"code":"unauthorized","message":"x"}}"#), .badKey)
        XCTAssertEqual(f(403, "<html>"), .failed)
        XCTAssertEqual(f(402, #"{"error":{"code":"pro_required"}}"#), .notEntitled)
        XCTAssertEqual(f(402, #"{"error":"translation_not_entitled"}"#), .notEntitled)
        XCTAssertEqual(f(429, #"{"error":{"code":"translation_quota_exhausted"}}"#), .translationQuota)
        XCTAssertEqual(f(429, #"{"code":"translation_quota_exhausted","error":"x"}"#), .translationQuota)
        XCTAssertEqual(f(429, #"{"error":{"code":"quota_exceeded"}}"#), .quota)
        XCTAssertEqual(f(409), .needsEpisode)
        XCTAssertEqual(f(404), .missing)
        XCTAssertEqual(f(500), .failed)
        XCTAssertEqual(f(400, #"{"error":{"message":"Bad"}}"#), .rejected("Bad"))
    }

    func testNetworkErrorsHideDetails() async {
        for (code, want) in [(URLError.Code.notConnectedToInternet, SubDLError.offline), (.timedOut, .failed)] {
            let c = await client { _ in throw URLError(code) }
            do { _ = try await c.quota(); XCTFail() } catch { XCTAssertEqual(error as? SubDLError, want) }
        }
        let none = SubDLClient { _ in XCTFail("kulcs nélkül nincs kérés"); return (Data(), 200) }
        do { _ = try await none.quota(); XCTFail() } catch { XCTAssertEqual(error as? SubDLError, .noKey) }
    }

    func testQuotaOnlyWhenRecognised() {
        func q(_ s: String) -> TranslationQuota { SubDL.parseQuota(Data(s.utf8)) }
        XCTAssertEqual(q(#"{"usage":{"ai":{"translations":{"eligible":true,"quota":{"limit":120,"used":3,"remaining":117}}}}}"#), .init(eligible: true, remaining: 117, limit: 120))
        XCTAssertEqual(q(#"{"usage":{"ai":{"translations":{"eligible":false,"quota":{"limit":0,"used":0}}}}}"#), .init(eligible: false, remaining: 0, limit: 0))
        for s in ["", "[]", #"{"plan":"pro","remaining":5}"#, #"{"usage":{"downloads":{"remaining":5}}}"#] { XCTAssertEqual(q(s), .init(), s) }
        XCTAssertNil(q(#"{"usage":{"ai":{"translations":{"quota":{"remaining":true}}}}}"#).remaining)
    }

    func testJobStates() throws {
        func j(_ s: String) throws -> TranslationJob { try SubDL.parseJob(Data(s.utf8)) }
        XCTAssertEqual(try j(#"{"request_id":"a","job":{"id":"a","status":"running","progress":40}}"#), .init(id: "a", phase: .running, progress: 40))
        XCTAssertEqual(try j(#"{"id":"a","status":"published","download_ready":false}"#).phase, .running, "csak a download_ready dönt")
        XCTAssertEqual(try j(#"{"request_id":"a","reused":true,"job":{"status":"reused","download_ready":true}}"#).phase, .ready)
        for s in ["failed", "aborted"] { XCTAssertEqual(try j(#"{"id":"a","status":"\#(s)"}"#).phase, .failed) }
        XCTAssertThrowsError(try j(#"{"job":{"status":"queued"}}"#))
        XCTAssertThrowsError(try j(#"{"request_id":"../me"}"#))
    }

    func testPendingJobsSurviveRestart() throws {
        let dir = try folder()
        let s = Subtitle(nID: "n", name: "Film.2020.WEB-X", language: .english, fileName: "Film.2020.WEB-X.en.srt")
        var store = TranslationStore(directory: dir)
        try store.add(.init(id: "j1", subtitle: s, started: Date()))
        try store.add(.init(id: "j0", subtitle: s, started: Date().addingTimeInterval(-40 * 86400)))
        let again = TranslationStore(directory: dir)
        XCTAssertEqual(again.jobs.map(\.id), ["j1"])
        XCTAssertEqual(again.jobs[0].name, "Film.2020.WEB-X.hu")
        XCTAssertEqual(PendingTranslation(id: "x", subtitle: .init(nID: "n", name: "Film.2020.H.264", language: .english), started: Date()).name, "Film.2020.H.264.hu")
        store.remove("j1")
        XCTAssertFalse(TranslationStore(directory: dir).jobs.contains { $0.id == "j1" })
        XCTAssertGreaterThan(TranslationPolling.delay(4), TranslationPolling.delay(0))
        XCTAssertEqual(TranslationPolling.delay(500), 30)
    }

    // MARK: Archívum

    private struct Entry {
        var name: String, data = Data("1\n00:00:01,000 --> 00:00:02,000\nSzia\n".utf8)
        var mode = 0x81A4, size: Int?, flags = 0, method = 0, packed: Data?
    }

    private func zip(_ entries: [Entry], count: Int? = nil) -> Data {
        func le(_ v: Int, _ n: Int) -> Data { Data((0..<n).map { UInt8(truncatingIfNeeded: v >> (8 * $0)) }) }
        var out = Data(), central = Data()
        for e in entries {
            let name = Data(e.name.utf8), body = e.packed ?? e.data, crc = Int(SubtitleArchive.crc32(e.data)), size = e.size ?? e.data.count
            let common = le(e.flags, 2) + le(e.method, 2) + le(0, 4) + le(crc, 4) + le(body.count, 4) + le(size, 4) + le(name.count, 2) + le(0, 2)
            central += le(0x02014B50, 4) + le(3 << 8 | 20, 2) + le(20, 2) + common + le(0, 2) + le(0, 2) + le(0, 2) + le(e.mode << 16, 4) + le(out.count, 4) + name
            out += le(0x04034B50, 4) + le(20, 2) + common + name + body
        }
        let n = count ?? entries.count
        return out + central + le(0x06054B50, 4) + le(0, 4) + le(n, 2) + le(n, 2) + le(central.count, 4) + le(out.count, 4) + le(0, 2)
    }

    private func folder() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    private func deflate(_ d: Data) throws -> Data { try (d as NSData).compressed(using: .zlib) as Data }

    func testHostileArchive() throws {
        let root = try folder(), dir = root.appendingPathComponent("cel")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = zip([
            Entry(name: "../../kint.srt"), Entry(name: "/etc/gyoker.srt"), Entry(name: "..\\..\\win.ass"),
            Entry(name: "link.srt", data: Data("/etc/passwd".utf8), mode: 0xA1FF),
            Entry(name: "mappa.srt/", mode: 0x41ED), Entry(name: "virus.exe"), Entry(name: "a.srt.command"), Entry(name: "olvass.txt"),
            Entry(name: "__MACOSX/._x.srt"), Entry(name: ".srt"), Entry(name: "a:b\u{202E}\u{1}.SRT"),
        ])
        let urls = try SubtitleArchive.save(try SubtitleArchive.items(data, name: "x"), to: dir)
        XCTAssertEqual(urls.map(\.lastPathComponent), ["kint.srt", "gyoker.srt", "win.ass", "felirat.srt", "a_b__.srt"])
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: dir.path)), Set(urls.map(\.lastPathComponent)), "archívum sem marad")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["cel"])
        XCTAssertThrowsError(try SubtitleArchive.items(zip([Entry(name: "virus.exe")]), name: "x")) { XCTAssertEqual($0 as? SubtitleFileError, .empty) }
    }

    func testArchiveLimits() throws {
        func error(_ d: Data) -> SubtitleFileError? {
            do { _ = try SubtitleArchive.items(d, name: "x.srt"); return nil } catch { return error as? SubtitleFileError }
        }
        let bomb = Data(count: 20 << 20)
        let packed = try deflate(bomb)
        XCTAssertNil(error(zip([Entry(name: "a.srt", data: bomb, method: 8, packed: packed)])))
        XCTAssertEqual(error(zip([Entry(name: "a.srt", data: bomb, size: 100, method: 8, packed: packed)])), .tooLarge, "hazug méret")
        XCTAssertEqual(error(zip((0..<4).map { Entry(name: "\($0).srt", data: bomb, method: 8, packed: packed) })), .tooLarge)
        XCTAssertEqual(error(zip((0..<301).map { Entry(name: "\($0).srt") })), .tooLarge)
        XCTAssertEqual(error(zip([Entry(name: "a.srt")], count: 5000)), .tooLarge)
        XCTAssertEqual(error(zip([Entry(name: "a.srt")], count: 3)), .damaged)
        XCTAssertEqual(error(zip([Entry(name: "a.srt", flags: 1)])), .damaged, "titkosított")
        XCTAssertEqual(error(zip([Entry(name: "a.srt", method: 8, packed: Data([1, 2, 3]))])), .damaged)
        XCTAssertEqual(error(Data([0x50, 0x4B, 3, 4])), .damaged)
        XCTAssertEqual(error(Data(count: SubtitleArchive.downloadLimit + 1)), .tooLarge)
        // Csonka vagy átírt archívum hibát adhat, de sosem állíthatja le az appot.
        let good = zip([Entry(name: "a.srt"), Entry(name: "b.srt", method: 8, packed: try deflate(Entry(name: "").data))])
        for i in 0..<good.count {
            _ = error(good.prefix(i))
            var broken = good
            broken[i] = 0xFF
            _ = error(broken)
        }
    }

    func testRealZipToolOutput() throws {
        let dir = try folder(), srt = Data(String(repeating: "Árvíztűrő\n", count: 500).utf8)
        try srt.write(to: dir.appendingPathComponent("Őszi film.srt"))
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        p.currentDirectoryURL = dir
        p.arguments = ["-q", "a.zip", "Őszi film.srt"]
        try p.run()
        p.waitUntilExit()
        let items = try SubtitleArchive.items(Data(contentsOf: dir.appendingPathComponent("a.zip")), name: "x")
        XCTAssertEqual(items.map(\.data), [srt])
        XCTAssertEqual(items[0].name.precomposedStringWithCanonicalMapping, "Őszi film.srt")
    }

    func testSavingNeverOverwrites() throws {
        let dir = try folder()
        func save(_ names: [String]) throws -> [String] { try SubtitleArchive.save(names.map { .init(name: $0, data: Data($0.utf8)) }, to: dir).map(\.lastPathComponent) }
        XCTAssertEqual(try save(["a.srt"]), ["a.srt"])
        XCTAssertEqual(try save(["a.srt", "x/a.srt"]), ["a (2).srt", "a (3).srt"])
        XCTAssertEqual(try save(["a.idx", "a.sub"]), ["a.idx", "a.sub"])
        try Data().write(to: dir.appendingPathComponent("b.sub"))
        XCTAssertEqual(try save(["b.idx", "b.sub"]), ["b (2).idx", "b (2).sub"], "a pár együtt kap sorszámot")
        // Meglévő hivatkozáson keresztül sem ír máshová.
        try FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("c.srt"), withDestinationURL: dir.appendingPathComponent("celpont"))
        XCTAssertEqual(try save(["c.srt"]), ["c (2).srt"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("celpont").path))
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent("a.srt")), Data("a.srt".utf8))
        XCTAssertThrowsError(try SubtitleArchive.save([.init(name: "a.srt", data: Data())], to: dir.appendingPathComponent("nincs"))) {
            XCTAssertEqual($0 as? SubtitleFileError, .folder)
        }
        XCTAssertLessThan(try save([String(repeating: "ő", count: 300) + ".srt"])[0].utf8.count, 255)
    }

    func testPlainFiles() throws {
        func name(_ text: String, _ n: String) throws -> String { try SubtitleArchive.items(Data(text.utf8), name: n)[0].name }
        XCTAssertEqual(try name("1\n00:00:01,000 --> 00:00:02,000\nx", "Film.srt"), "Film.srt")
        XCTAssertEqual(try name("1\n00:00:01,000 --> 00:00:02,000\nx", "Film.2020.H.264"), "Film.2020.H.264.srt")
        XCTAssertEqual(try name("WEBVTT\n\n", "Film"), "Film.vtt")
        XCTAssertEqual(try name("[Script Info]\n", "Film"), "Film.ass")
        for bad in ["<!DOCTYPE html>", #"{"error":"x"}"#, "", "valami"] { XCTAssertThrowsError(try name(bad, bad == "valami" ? "Film" : "Film.srt")) }
    }
}
