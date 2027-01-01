import AppKit
import XCTest
@testable import NCoreKit
@testable import nCoreApp

@MainActor
final class PopupTests: XCTestCase {
    private func item(_ n: Int) -> Popup { .torrent(Torrent(id: "\(n)")) }

    func testMigrationKeepsTheListSetting() {
        let name = "ncore-teszt-\(UUID().uuidString)", d = UserDefaults(suiteName: name)!
        defer { d.removePersistentDomain(forName: name) }
        DetailPlace.migrate(d)
        XCTAssertNil(d.string(forKey: SettingsKey.listDetails), "új telepítésnél az alapérték él")
        d.set(false, forKey: SettingsKey.inlineDetails)
        DetailPlace.migrate(d)
        XCTAssertEqual(d.string(forKey: SettingsKey.listDetails), "side")
        d.set(true, forKey: SettingsKey.inlineDetails)
        DetailPlace.migrate(d)
        XCTAssertEqual(d.string(forKey: SettingsKey.listDetails), "side", "csak egyszer áll át")
        d.removeObject(forKey: SettingsKey.listDetails)
        DetailPlace.migrate(d)
        XCTAssertEqual(d.string(forKey: SettingsKey.listDetails), "below")
        XCTAssertNil(d.string(forKey: SettingsKey.gridDetails))
    }

    func testStack() {
        var s = PopupStack()
        s.step(to: item(9))
        XCTAssertNil(s.top, "zárt ablakban a nyíl nem nyit meg semmit")
        s.open(item(1)); s.open(item(1)); s.open(item(2))
        XCTAssertEqual(s.items.map(\.id), ["torrent:1", "torrent:2"])
        s.step(to: item(3))
        XCTAssertTrue(s.stepped)
        s.back()
        XCTAssertEqual(s.top?.id, "torrent:1")
        XCTAssertFalse(s.stepped)
        s.close()
        XCTAssertNil(s.top)
    }

    func testKeys() {
        XCTAssertEqual(PopupKey(code: 53, modifiers: [], editing: false), .close)
        XCTAssertEqual(PopupKey(code: 126, modifiers: [.numericPad, .function], editing: false), .previous)
        XCTAssertEqual(PopupKey(code: 125, modifiers: [.numericPad, .function], editing: false), .next)
        XCTAssertNil(PopupKey(code: 125, modifiers: [], editing: true), "szövegmezőben a mezőé")
        XCTAssertNil(PopupKey(code: 53, modifiers: [], editing: true))
        XCTAssertNil(PopupKey(code: 125, modifiers: [.control, .option], editing: false), "a VoiceOver nyila nem lép")
        XCTAssertNil(PopupKey(code: 0, modifiers: [], editing: false))
    }

    private final class Feed {
        var items = [1, 2], current: Int? = 1, more = true, loading = false, failed = false, loads = 0
        /// Betöltésenként az új elemek; nil hibát jelent.
        var pages: [[Int]?] = []
        @MainActor func source(_ t: PopupTests) -> PopupPager.Source {
            .init(order: { self.items.map(t.item) }, current: { self.current.map(t.item) }, hasMore: { self.more }, loading: { self.loading }, failed: { self.failed }, load: {
                self.loads += 1
                self.loading = true
                self.failed = false
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(10))
                    if let new = self.pages.isEmpty ? [] : self.pages.removeFirst() { self.items += new } else { self.failed = true }
                    self.loading = false
                }
            }, show: { self.current = Int($0.id.dropFirst(8)) })
        }
    }

    private func settle(_ p: PopupPager) async throws { for _ in 0..<400 where p.waiting { try await Task.sleep(for: .milliseconds(5)) } }

    func testPagerLoadsMoreAtTheEnd() async throws {
        let f = Feed(), p = PopupPager(), s = f.source(self)
        p.step(-1, in: s)
        XCTAssertEqual(f.current, 1, "az elején nincs hova")
        p.step(1, in: s)
        XCTAssertEqual(f.current, 2)
        XCTAssertEqual(f.loads, 0)
        // Az első új oldal nem hoz új elemet, a második igen.
        f.pages = [[], [3]]
        p.step(1, in: s)
        p.step(1, in: s)
        try await settle(p)
        XCTAssertEqual(f.current, 3)
        XCTAssertEqual(f.loads, 2)
        f.pages = [nil]
        p.step(1, in: s)
        try await settle(p)
        XCTAssertEqual(f.loads, 3, "hiba után nem próbálkozik magától")
        f.more = false
        p.step(1, in: s)
        XCTAssertFalse(p.waiting)
        XCTAssertEqual(f.current, 3)
    }

    func testPagerRespectsClosingWhileLoading() async throws {
        let f = Feed(), p = PopupPager()
        f.current = 2
        f.pages = [[3]]
        p.step(1, in: f.source(self))
        f.current = nil
        try await settle(p)
        XCTAssertNil(f.current)
    }

    func testRowEndOfOpenedTile() {
        typealias S = GridSection<SavedFilm, Never, Never>
        XCTAssertNil(S.cut(nil, columns: 4, count: 10))
        XCTAssertEqual(S.cut(0, columns: 4, count: 10), 4)
        XCTAssertEqual(S.cut(7, columns: 4, count: 10), 8)
        XCTAssertEqual(S.cut(9, columns: 4, count: 10), 10)
        XCTAssertEqual(S.cut(2, columns: 1, count: 10), 3)
    }

    func testCoverFollowsTheTable() {
        func rows(_ l: [String]) -> Int { InfoLayout.coverRows(l.map { InfoRow(label: $0, value: "x", url: nil) }) }
        XCTAssertEqual(rows(["Rendező", "IMDb link", "Egyéb link", "Megjegyzés"]), 3)
        XCTAssertEqual(rows(["Rendező", "Hossz"]), 2)
        XCTAssertEqual(rows([]), 0)
        // 40 000 pontnyi szövegterület: a keskenyebb táblázat magasabb.
        let c = InfoLayout.cover(width: 800, minimum: 190, text: 250) { 150_000 / (800 - $0) + 40 }
        XCTAssertEqual(c.height, 150_000 / (800 - c.width) + 40, accuracy: 3)
        XCTAssertEqual(c.width / c.height, 2 / 3, accuracy: 0.01)
        XCTAssertEqual(InfoLayout.cover(width: 800, minimum: 190, text: 250) { _ in 50 }.height, 190, "rövid táblázatnál a szokásos méret")
        let narrow = InfoLayout.cover(width: 400, minimum: 190, text: 250) { _ in 900 }
        XCTAssertEqual(narrow.width, 150, accuracy: 1, "marad hely a szövegnek")
    }
}
