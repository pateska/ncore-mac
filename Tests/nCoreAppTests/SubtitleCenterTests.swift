import XCTest
@testable import NCoreKit
@testable import nCoreApp

/// Kitalált SubDL-lel; valódi fordítás nem indulhat.
@MainActor
final class SubtitleCenterTests: XCTestCase {
    private actor Fake {
        var posts = 0, polls = 0, quotaCalls = 0
        var post: (String, Int)? = (#"{"request_id":"j1","job":{"status":"queued"}}"#, 202)
        /// Ennyi lekérdezés után van kész.
        var readyAfter = 2
        var failing = false, downloadStatus = 200
        func set(post: (String, Int)?) { self.post = post }
        func set(readyAfter: Int, failing: Bool = false) { (self.readyAfter, self.failing) = (readyAfter, failing) }

        func answer(_ r: URLRequest) async throws -> (Data, Int) {
            func out(_ s: String, _ n: Int = 200) -> (Data, Int) { (Data(s.utf8), n) }
            let path = r.url!.path
            if r.httpMethod == "POST" {
                posts += 1
                try await Task.sleep(for: .milliseconds(20))
                guard let post else { throw URLError(.networkConnectionLost) }
                return out(post.0, post.1)
            }
            if path.hasSuffix("/me") { quotaCalls += 1; return out(#"{"usage":{"ai":{"translations":{"eligible":true,"quota":{"remaining":\#(120 - posts)}}}}}"#) }
            if path.hasSuffix("/search") {
                return out(r.url!.query!.contains("languages=EN") ? #"{"subtitles":[{"release_name":"Film.2020.WEB-X","n_id":"n1","url":"/subtitle/n1.zip"}]}"# : #"{"subtitles":[]}"#)
            }
            if path.hasSuffix("/download") || path.hasSuffix(".zip") { return out("1\n00:00:01,000 --> 00:00:02,000\nSzia\n") }
            polls += 1
            if failing { return out(#"{"id":"j1","status":"failed"}"#) }
            return out(#"{"id":"j1","status":"running","progress":50,"download_ready":\#(polls >= readyAfter)}"#)
        }
    }

    private var dir: URL!
    private let fake = Fake()
    private let subtitle = Subtitle(nID: "n1", name: "Film.2020.WEB-X", language: .english, url: URL(string: "https://dl.subdl.com/subtitle/n1.zip"))

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }

    private func center(key: String? = "k", wait: Double = 0.01) async -> SubtitleCenter {
        let fake = fake, dir = dir!
        let c = SubtitleCenter(client: SubDLClient { try await fake.answer($0) }, directory: dir, folder: { dir }, wait: { _ in try await Task.sleep(for: .seconds(wait)) })
        await c.useKey(key)
        return c
    }

    private func until(_ what: String, _ test: () -> Bool) async throws {
        for _ in 0..<500 where !test() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(test(), what)
    }

    private var saved: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasSuffix("srt") }.sorted() }

    func testSearchThenDownload() async throws {
        let c = await center()
        var t = Torrent(id: "1")
        t.title = "Film.2020.WEB-X"
        t.type = "hd"
        c.search(SubtitleQuery(t, imdbID: "tt1")!, for: "1")
        XCTAssertEqual(c.found["1"]?.loading, true)
        try await until("találat") { c.found["1"]?.items.count == 1 }
        XCTAssertTrue(c.offersTranslation("1"))
        try await until("keret") { c.quota.remaining == 120 }
        c.download(subtitle)
        c.download(subtitle)
        try await until("mentés") { if case .saved = c.files["n1"] { true } else { false } }
        XCTAssertEqual(saved, ["Film.2020.WEB-X.srt"])
        let posts = await fake.posts
        XCTAssertEqual(posts, 0, "a keresés és a letöltés nem fordít")
    }

    func testNoKeyMakesNoRequest() async {
        let c = await center(key: nil)
        c.search(SubtitleQuery({ var t = Torrent(id: "1"); t.title = "F.2020.WEB-X"; t.type = "hd"; return t }(), imdbID: "tt1")!, for: "1")
        XCTAssertEqual(c.found["1"]?.error, .noKey)
    }

    func testDoubleClickStartsOneTranslation() async throws {
        let c = await center()
        var notices: [String] = []
        c.notify = { notices.append($0) }
        c.translate(subtitle)
        c.translate(subtitle)
        XCTAssertEqual(c.jobs["n1"], .starting)
        try await until("fut") { if case .running = c.jobs["n1"] { true } else { false } }
        c.translate(subtitle)
        try await until("kész") { if case .saved = c.jobs["n1"] { true } else { false } }
        c.translate(subtitle)
        let posts = await fake.posts
        XCTAssertEqual(posts, 1)
        XCTAssertEqual(saved, ["Film.2020.WEB-X.hu.srt"])
        XCTAssertEqual(notices.count, 1)
        XCTAssertEqual(TranslationStore(directory: dir).jobs, [])
        try await until("frissült keret") { c.quota.remaining == 119 }
    }

    func testRestartResumesWithoutNewJob() async throws {
        await fake.set(readyAfter: 1000)
        do {
            let c = await center()
            c.translate(subtitle)
            try await until("fut") { if case .running = c.jobs["n1"] { true } else { false } }
            // Kilépés közben.
            await c.useKey(nil)
            if case .paused = c.jobs["n1"] {} else { XCTFail() }
            c.translate(subtitle)
        }
        XCTAssertEqual(TranslationStore(directory: dir).jobs.map(\.id), ["j1"])
        await fake.set(readyAfter: 0)
        let c = await center()
        try await until("kész") { if case .saved = c.jobs["n1"] { true } else { false } }
        let posts = await fake.posts
        XCTAssertEqual(posts, 1)
        XCTAssertEqual(saved, ["Film.2020.WEB-X.hu.srt"])
    }

    func testMissingFolderKeepsTheJob() async throws {
        let fake = fake, dir = dir!
        await fake.set(readyAfter: 0)
        var target = dir.appendingPathComponent("nincs")
        let c = SubtitleCenter(client: SubDLClient { try await fake.answer($0) }, directory: dir, folder: { target }, wait: { _ in })
        await c.useKey("k")
        c.translate(subtitle)
        try await until("megállt") { if case .paused = c.jobs["n1"] { true } else { false } }
        XCTAssertEqual(TranslationStore(directory: dir).jobs.count, 1)
        target = dir
        c.resume(subtitle)
        try await until("kész") { if case .saved = c.jobs["n1"] { true } else { false } }
        let posts = await fake.posts
        XCTAssertEqual(posts, 1)
    }

    func testRefusals() async throws {
        await fake.set(post: (#"{"error":{"code":"pro_required"}}"#, 402))
        let a = await center()
        a.translate(subtitle)
        try await until("nincs csomag") { a.notEntitled }
        XCTAssertNil(a.jobs["n1"])
        XCTAssertFalse(a.offersTranslation("1"))

        await fake.set(post: (#"{"error":{"code":"translation_quota_exhausted"}}"#, 429))
        let b = await center()
        b.translate(subtitle)
        try await until("nincs keret") { b.jobs["n1"]?.allowsStart == true }
        XCTAssertEqual(b.quota.remaining, 0)

        // Elveszett válasznál nem próbálja újra magától.
        await fake.set(post: nil)
        let c = await center()
        c.translate(subtitle)
        try await until("bizonytalan") { c.jobs["n1"]?.allowsStart == true }
        try await Task.sleep(for: .milliseconds(80))
        let posts = await fake.posts
        XCTAssertEqual(posts, 3)
    }

    func testFailedJobCanBeStartedAgain() async throws {
        await fake.set(readyAfter: 5, failing: true)
        let c = await center()
        c.translate(subtitle)
        try await until("sikertelen") { c.jobs["n1"]?.allowsStart == true }
        XCTAssertEqual(TranslationStore(directory: dir).jobs, [])
        XCTAssertEqual(saved, [])
    }
}
