import XCTest
@testable import NCoreKit

/// Kitalált oldalakkal; a fejléc és a profil valódi szerkezete ismeretlen, ezért többféle alak is szerepel.
final class AccountTests: XCTestCase {
    private func row(_ id: Int, _ title: String, left: String, ratio: String, odd: Bool = false) -> String {
        """
        <div class="hnr_all\(odd ? "2" : "")"><div class="hnr_tname"><a href="torrents.php?action=details&id=\(id)" onclick="torrent(\(id)); return false;" title="\(title)"><nobr>\(title.prefix(8))...</nobr></a></div>
        <div class="hnr_tstart">2026-12-20 10:00</div><div class="hnr_tlastactive">2026-12-30 09:00</div><div class="hnr_tseed"><span class="stopped">Leállítva</span></div>
        <div class="hnr_tup">1.20 GiB</div><div class="hnr_tdown">8.40 GiB</div><div class="hnr_ttimespent"><span class="x">\(left)</span></div><div class="hnr_tratio"><span class="x">\(ratio)</span></div></div>
        """
    }
    private let summary = """
    <dl><div class="dt">Hit'n'runolt torrentek száma:</div><div class="dd">3</div><div class="dt">Lehetséges hit'n'runok száma:</div><div class="dd">10</div>
    <div class="dt">Hit'n'runolható torrentek száma:</div><div class="dd">2</div><div class="dt">Hit'n'runolt hónapok száma:</div><div class="dd">1</div></dl>
    """

    func testHitRunPageByLabelAndOwing() throws {
        let p = try Parser.hitRuns("<body>\(summary)" + row(1, "Kitalalt.Film.2020", left: "46ó 41p", ratio: "0.143") + row(2, "Kesz.Film.2021", left: "-", ratio: "0.300", odd: true)
            + row(3, "Visszatoltve.Film", left: "12ó 5p", ratio: "1.002") + row(4, "Hosszu.Film", left: "2n 3ó", ratio: "0,5", odd: true) + "</body>")
        XCTAssertEqual(p.summary.map(\.value), ["10", "2", "1", "3"], "a címke dönt, nem a sorrend")
        XCTAssertEqual(p.torrents.count, 4)
        let t = p.torrents[0]
        XCTAssertEqual([t.id, t.title, t.status, t.uploaded, t.downloaded, t.remaining, t.ratio], ["1", "Kitalalt.Film.2020", "Leállítva", "1.20 GiB", "8.40 GiB", "46ó 41p", "0.143"])
        XCTAssertEqual(p.owing.map(\.id), ["4", "1"])
    }

    func testOwingRule() {
        func owes(_ left: String, _ ratio: String) -> Bool { var h = HitRun(id: "1"); (h.remaining, h.ratio) = (left, ratio); return h.owes }
        XCTAssertTrue(owes("46ó 41p", "0.9"))
        XCTAssertTrue(owes("5p", ""))
        XCTAssertTrue(owes("30mp", "0"))
        XCTAssertTrue(owes("3 valami", "0.1"), "érthetetlen idő mellett inkább szól")
        for (l, r) in [("", "0.1"), ("-", "0.1"), ("0ó 0p", "0.1"), ("-2ó 5p", "0.1"), ("Teljesítve", "0.1"), ("46ó", "1.0"), ("46ó", "1,250")] { XCTAssertFalse(owes(l, r), "\(l) \(r)") }
        XCTAssertEqual(HitRun.minutes("1 nap 2 óra 3 perc"), 1440 + 123)
        XCTAssertNil(HitRun.minutes("99999999999999999999ó"))
    }

    func testEmptyListIsNotAnErrorButUnknownPageIs() throws {
        XCTAssertEqual(try Parser.hitRuns(summary).owing, [])
        XCTAssertThrowsError(try Parser.hitRuns("<p>Karbantartás</p>"))
        XCTAssertThrowsError(try Parser.hitRuns(summary + "<div class='hnr_all'>más szerkezet</div>"))
    }

    func testAccountFromSeveralLayouts() {
        XCTAssertEqual(Parser.account("<a href='profile.php'>Profil</a><a href='profile.php'>MintaJanos</a>"), Account(name: "MintaJanos"))
        XCTAssertEqual(Parser.account("<a href='profile.php'>Mas</a><div id='infosav_adatok'><a href='profile.php'>MintaJanos</a> Pontok: 12 Fel: <span class='list_alert'>3</span> <a href='hitnrun.php'>Hit'n'run</a></div>").name, "MintaJanos", "a fejléc az első")
        XCTAssertEqual(Parser.account("<a href='profile.php?id=5'>MintaJanos</a>"), Account(name: "MintaJanos"))
        XCTAssertEqual(Parser.account("<a href='profile.php?id=5'>Egyik</a><a href='profile.php?id=6'>Masik</a>").name, nil, "két név közül nem választ")
        XCTAssertEqual(Parser.account("<div class='box_torrent'><a href='profile.php?id=9'>Feltolto</a></div>"), Account())
        XCTAssertEqual(Parser.account(""), Account())
        let p = Parser.profile("<div>Felhasználónév:</div><div>MintaJanos</div><img src='/avatars/5.jpg'>")
        XCTAssertEqual(p, Account(name: "MintaJanos", picture: URL(string: "https://ncore.pro/avatars/5.jpg")))
        XCTAssertNil(Parser.profile("<img src='/img/noavatar.png'>").picture)
        XCTAssertNil(Parser.profile("<img src='javascript:avatar'>").picture)
    }

    // MARK: Váz

    func testStructureKeepsNothingPersonal() throws {
        let key = "a1b2c3d4e5f60718293a4b5c6d7e8f90"
        let html = """
        <html><head><title>Titkos Cím</title></head><body class="oldal MintaJanos" id="user_987654">
        <!-- MintaJanos megjegyzes --><script>var key='\(key)'</script>
        <div id="infobar" data-user="MintaJanos" data-987="1"><a class="user-mintajanos k\(key)" href="profile.php?id=987654&key=\(key)" title="MintaJanos">MintaJanos</a>
        <span class="arany r241">Arány:</span> 2.41 <img src="/avatars/987654.jpg" alt="MintaJanos" onclick="x('\(key)')"></div>
        <div class="hnr_all" style="background:url(/u/MintaJanos.png)"><div class="hnr_tup">1.20 GiB</div><a title="Kitalalt.Film.2020" onclick="torrent(4455667)">Kitalalt</a></div>
        <input name="email" value="minta@example.com"><textarea>Titkos level</textarea><p class="kitalalt">Kitalalt szoveg Budapest</p><mintajanos>x</mintajanos>
        </body></html>
        """
        for names in [["MintaJanos"], []] {
            let out = try PageStructure.outline(html, names: names), low = out.lowercased()
            for secret in ["mintajanos", key, "a1b2", "987654", "4455667", "2.41", "241", "1.20", "kitalalt", "minta@", "example", "titkos", "budapest", "megjegyzes", "gib"] {
                XCTAssertFalse(low.contains(secret), "\(secret) benne maradt:\n\(out)")
            }
            for kept in ["#infobar", ".hnr_all", ".hnr_tup", "href={profile.php + azonosító}", "src={avatar}", "onclick={…}"] { XCTAssertTrue(out.contains(kept), "\(kept) hiányzik:\n\(out)") }
        }
        // Ékezetes név ékezet nélkül is felismerhető.
        XCTAssertFalse(try PageStructure.outline("<div class='arvizturo'>Árvíztűrő</div>").contains("arvizturo"))
    }

    func testStructureDoesNotRevealCounts() throws {
        let one = try PageStructure.outline("<ul>" + String(repeating: "<li class='sor'>Egy</li>", count: 2) + "</ul>")
        XCTAssertEqual(one, try PageStructure.outline("<ul>" + String(repeating: "<li class='sor'>Ketto</li>", count: 9) + "</ul>"))
    }
}
