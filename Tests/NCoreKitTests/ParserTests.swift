import XCTest
@testable import NCoreKit

final class ParserTests: XCTestCase {
    func testSearchRow() throws {
        let page = try Parser.search("""
        <html><head><link rel="alternate" href="/rss.php?key=abc123" title="RSS"></head><body>
        <div class="box_torrent"><div class="box_alap_img"><a href="/torrents.php?tipus=xvid_hun"><img class="categ_link"></a></div>
        <div class="box_nagy"><div class="box_nev2"><div class="tabla_szoveg"><div class="torrent_txt">
        <a href="torrents.php?action=details&id=42" onclick="torrent(42); return false;" title="Teszt &amp; próba"><nobr>Teszt</nobr></a>
        <div class='torrent_txt_also'><div class="infobar"><img onmouseout="elrejt('borito42')"
        onmouseover="mutat('https://img.example.com/covers/x?1', '300', 'borito42', this)" class="infobar_ico"></div>
        <div class="siterank"><span title="Test title">Test...</span></div></div></div></div></div>
        <div class="box_feltoltve2">2021-06-10<br>08:00:19</div><div class="box_meret2">699.82 MiB</div>
        <div class="box_s2"><a class="torrent" href="#">6</a></div><div class="box_l2"><a class="torrent" href="#">1</a></div>
        <div class="box_feltolto2"><span class="feltolto_szin">Anonymous</span></div></div></div>
        <div id="pager_bottom"><a href="#" id="nPa"><strong>26-50</strong></a></div></body></html>
        """)
        XCTAssertEqual(page.key, "abc123")
        XCTAssertTrue(page.hasMore)
        let t = try XCTUnwrap(page.torrents.first)
        XCTAssertEqual(t.id, "42")
        XCTAssertEqual(t.title, "Teszt & próba")
        XCTAssertEqual(t.altTitle, "Test title")
        XCTAssertEqual(t.type, "xvid_hun")
        XCTAssertEqual(t.coverURL?.absoluteString, "https://img.example.com/covers/x?1")
        XCTAssertEqual(t.uploaded, "2021-06-10 08:00:19")
        XCTAssertEqual(t.seeders, 6)
        XCTAssertEqual(t.leechers, 1)
    }

    func testEmptyAndUnexpected() throws {
        XCTAssertTrue(try Parser.search(#"<div class="lista_mini_error">Nincs találat!</div>"#).torrents.isEmpty)
        XCTAssertThrowsError(try Parser.search("<p>valami más</p>"))
    }

    func testDetails() throws {
        let d = try Parser.details("""
        <div class="torrent_reszletek_cim">Teszt.2020</div>
        <a class="fancy_groups" href="https://img.example.com/1"><img></a>
        <div class="torrent_reszletek"><div class="torrent_col2">
        <div class="dt">Méret:</div><div class="dd">1.69 GiB (18 bájt)</div>
        <div class="dt">Tech info:</div><div class="dd"><a>Mutat</a></div></div></div>
        <div class="download"><a href="torrents.php?action=download&amp;id=42&amp;key=abc">Letöltés</a></div>
        <div class="torrent_leiras"><table><tbody><tr><td class="inforbar_img"><img src="https://img.example.com/c"></td>
        <td class="inforbar_txt"><div class="infobar_title"> Teszt<br> (Test)</div><table><tbody>
        <tr><td>Rendező:</td><td>Valaki</td></tr>
        <tr><td>IMDb link:</td><td><a href="https://none.st/?q=https://imdb.com/title/tt1">imdb</a></td></tr>
        <tr><td>Egyéb link:</td><td><a href="https://none.st/?q=javascript:alert(1)">x</a></td></tr>
        </tbody></table></td></tr></tbody></table></div>
        <div class="torrent_leiras proba42">Első sor<br><br>Második sor</div>
        <div class="torrent_leiras">Akik eddig megköszönték:<div id="ncoreKoszonetAjax">x</div></div>
        """)
        XCTAssertEqual(d.title, "Teszt.2020")
        XCTAssertEqual(d.coverURL?.absoluteString, "https://img.example.com/c")
        XCTAssertEqual(d.screenshots.count, 1)
        XCTAssertEqual(d.info.map(\.label), ["Rendező", "IMDb link", "Egyéb link"])
        XCTAssertEqual(d.info[1].url?.absoluteString, "https://imdb.com/title/tt1")
        XCTAssertNil(d.info[2].url)
        XCTAssertEqual(d.stats.map(\.label), ["Méret"])
        XCTAssertEqual(d.description, "Első sor\n\nMásodik sor")
        XCTAssertEqual(d.downloadURL?.absoluteString, "https://ncore.pro/torrents.php?action=download&id=42&key=abc")
    }

    func testQueryEncoding() {
        var q = Query()
        q.text = "a+b & ő"
        XCTAssertTrue(q.url(page: 2).absoluteString.contains("mire=a%2Bb%20%26%20%C5%91"))
        XCTAssertTrue(q.url(page: 2).absoluteString.contains("oldal=2"))
    }
}
