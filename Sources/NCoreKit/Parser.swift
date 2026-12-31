import Foundation
import SwiftSoup

public enum NCoreError: LocalizedError, Equatable {
    case notLoggedIn, badStatus(Int), unexpectedPage, notATorrent, torrentMissing, noNFO, badRatings, favouritesUnreadable
    public var errorDescription: String? {
        switch self {
        case .notLoggedIn: "Nem vagy bejelentkezve."
        case .badStatus(let code): "Az nCore hibát adott vissza (\(code))."
        case .unexpectedPage: "Az oldal szerkezete nem a várt. Lehet, hogy megváltozott az nCore."
        case .notATorrent: "A letöltött fájl nem torrent."
        case .torrentMissing: "Ez a torrent nem található az nCore-on. Valószínűleg törölték."
        case .noNFO: "Ehhez a torrenthez nem érkezett NFO."
        case .badRatings: "Az IMDb-pontszámok fájlja hibás."
        case .favouritesUnreadable: "A kedvencek fájlja nem olvasható, ezért nem mentek bele."
        }
    }
}

public enum Parser {
    static let base = "https://ncore.pro/"

    public static func search(_ html: String) throws -> SearchPage {
        let doc = try SwiftSoup.parse(html, base)
        let boxes = try doc.select("div.box_torrent").array()
        if boxes.isEmpty, try doc.select(".lista_mini_error").isEmpty() { throw NCoreError.unexpectedPage }
        let torrents = try boxes.compactMap(row)
        if !boxes.isEmpty && torrents.isEmpty { throw NCoreError.unexpectedPage }
        let rss = try doc.select("link[href*=rss.php?key=]").first()?.attr("href")
        let key = rss?.components(separatedBy: "key=").last?.components(separatedBy: "&").first
        return SearchPage(torrents: torrents, hasMore: try !doc.select("#nPa").isEmpty(), key: key, account: account(doc))
    }

    private static func row(_ box: Element) throws -> Torrent? {
        guard let link = try box.select(".torrent_txt a[href*=id=], .torrent_txt2 a[href*=id=]").first(),
              let id = firstMatch("[?&]id=([0-9]+)", in: try link.attr("href")) else { return nil }
        var t = Torrent(id: id)
        t.title = try link.attr("title")
        if t.title.isEmpty { t.title = try link.text() }
        if let alt = try box.select(".siterank span").first() { t.altTitle = try alt.attr("title") }
        if let cat = try box.select(".box_alap_img a[href*=tipus=]").first() {
            t.type = firstMatch("tipus=([a-z0-9_]+)", in: try cat.attr("href")) ?? ""
        }
        if let ico = try box.select("img.infobar_ico").first() {
            t.coverURL = firstMatch("mutat\\(\\s*'([^']+)'", in: try ico.attr("onmouseover")).flatMap(webURL)
        }
        func text(_ css: String) throws -> String { try box.select(css).first()?.text() ?? "" }
        t.size = try text(".box_meret2")
        t.uploaded = try text(".box_feltoltve2")
        t.uploader = try text(".box_feltolto2")
        t.seeders = Int(try text(".box_s2")) ?? 0
        t.leechers = Int(try text(".box_l2")) ?? 0
        for a in try box.select("a[href*=/tt]").array() where t.imdbID == nil {
            t.imdbID = imdbID(in: try a.attr("href"))
        }
        if let a = try box.select("a.infolink").first() { t.siteScore = score(in: try a.text()) }
        t.derive()
        return t
    }

    public static func details(_ html: String) throws -> TorrentDetails {
        let doc = try SwiftSoup.parse(html, base)
        guard let title = try doc.select(".torrent_reszletek_cim").first() else {
            // Az oldal kerete megvan, de torrent nincs rajta: törölték.
            throw try doc.select("#infosav, .fobox_tartalom").isEmpty() ? NCoreError.unexpectedPage : .torrentMissing
        }
        var d = TorrentDetails()
        d.title = try title.text()
        d.infoTitle = try doc.select(".infobar_title").first()?.text() ?? ""
        d.coverURL = try doc.select(".inforbar_img img").first().flatMap { webURL(try $0.attr("src")) }
        d.screenshots = try doc.select("a.fancy_groups").array().compactMap { webURL(try $0.attr("href")) }

        for tr in try doc.select(".inforbar_txt tr").array() {
            let cells = try tr.select("> td").array()
            guard cells.count == 2 else { continue }
            let value = try cells[1].text()
            guard !value.isEmpty else { continue }
            let url = try cells[1].select("a[href*=?q=http]").first()
                .flatMap { try $0.attr("href").components(separatedBy: "?q=").dropFirst().joined(separator: "?q=") }
                .flatMap(webURL)
            d.info.append(InfoRow(label: trimLabel(try cells[0].text()), value: value, url: url))
        }
        for dt in try doc.select(".torrent_reszletek .dt").array() {
            guard let dd = try dt.nextElementSibling(), dd.hasClass("dd") else { continue }
            let value = try dd.text()
            // A "Mutat" gombok külön kérést indítanának, itt nincs értékük.
            guard !value.isEmpty, value != "Mutat" else { continue }
            d.stats.append(InfoRow(label: trimLabel(try dt.text()), value: value, url: nil))
        }
        for block in try doc.select(".torrent_leiras").array() {
            if try !block.select(".inforbar_txt, #ncoreKoszonetAjax").isEmpty() { continue }
            let text = try plainText(block)
            if !text.isEmpty { d.description += (d.description.isEmpty ? "" : "\n\n") + text }
        }
        if let a = try doc.select(".download a[href*=action=download]").first() {
            d.downloadURL = webURL(try a.attr("href"))
        }
        for a in try doc.select(".inforbar_txt a[href*=/tt]").array() where d.imdbID == nil {
            d.imdbID = imdbID(in: try a.attr("href"))
        }
        d.type = try doc.select(".torrent_reszletek a[href*=tipus=]").array().compactMap { firstMatch("tipus=([a-z0-9_]+)", in: try $0.attr("href")) }
            .first { t in Category.groups.contains { $0.types.contains(t) } }
        d.hasNFO = try !doc.select("[onclick*=getNfo]").isEmpty()
        return d
    }

    static func imdbID(in s: String) -> String? { firstMatch("/(tt[0-9]{7,10})(?![0-9])", in: s) }

    /// "[imdb: 6.3]" → 6.3; a 0 azt jelenti, hogy nincs pontszám.
    static func score(in s: String) -> Double? {
        guard let v = firstMatch("(?i)imdb:?\\s*([0-9]{1,2}(?:[.,][0-9])?)(?![0-9])", in: s)
            .flatMap({ Double($0.replacingOccurrences(of: ",", with: ".")) }), v > 0, v <= 10 else { return nil }
        return v
    }

    /// Az NFO szövege a sortörések és szóközök megtartásával.
    static func nfo(_ data: Data) throws -> String {
        let raw = String(data: data, encoding: .utf8) ?? cp437(data)
        var out = raw
        if raw.contains("<") {
            let doc = try SwiftSoup.parse(raw, base)
            guard let root = try doc.select("pre").first() ?? doc.body() else { throw NCoreError.noNFO }
            let pre = root.tagName() == "pre"
            out = ""
            func walk(_ node: Node) {
                if let t = node as? TextNode {
                    // <pre> nélkül a sortörést a <br> adja, a forrás sorvégei nem számítanak.
                    out += pre ? t.getWholeText() : t.getWholeText().replacingOccurrences(of: "\n", with: "")
                } else if let e = node as? Element {
                    let tag = e.tagName()
                    if tag == "script" || tag == "style" { return }
                    if tag == "br" { out += "\n"; return }
                    e.getChildNodes().forEach(walk)
                    if ["div", "p"].contains(tag), !out.hasSuffix("\n") { out += "\n" }
                }
            }
            root.getChildNodes().forEach(walk)
        }
        out = out.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{a0}", with: " ")
        while let c = out.last, c.isWhitespace { out.removeLast() }
        while let end = out.firstIndex(of: "\n"), out[..<end].allSatisfy(\.isWhitespace) { out.removeSubrange(...end) }
        guard !out.isEmpty else { throw NCoreError.noNFO }
        return out
    }

    static func cp437(_ data: Data) -> String {
        let e = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosLatinUS.rawValue))
        return String(data: data, encoding: String.Encoding(rawValue: e)) ?? String(decoding: data, as: UTF8.self)
    }

    /// Csak http(s) címet enged át; a relatívakat az nCore-hoz igazítja.
    static func webURL(_ s: String) -> URL? {
        guard let u = URL(string: s, relativeTo: URL(string: base))?.absoluteURL,
              ["http", "https"].contains(u.scheme?.lowercased() ?? "") else { return nil }
        return u
    }

    static func plainText(_ el: Element) throws -> String {
        var out = ""
        func walk(_ node: Node) {
            if let t = node as? TextNode {
                let s = t.getWholeText().replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                out += (out.isEmpty || out.hasSuffix("\n")) ? String(s.drop(while: { $0 == " " })) : s
            } else if let e = node as? Element {
                let tag = e.tagName()
                if tag == "script" || tag == "style" { return }
                if tag == "br" { out += "\n"; return }
                e.getChildNodes().forEach(walk)
                if ["div", "p", "tr", "li"].contains(tag), !out.hasSuffix("\n") { out += "\n" }
            }
        }
        el.getChildNodes().forEach(walk)
        return out.replacingOccurrences(of: " *\n", with: "\n", options: .regularExpression)
            .replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func trimLabel(_ s: String) -> String { s.trimmingCharacters(in: CharacterSet(charactersIn: ": ")) }

    static func firstMatch(_ pattern: String, in s: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              let r = Range(m.range(at: 1), in: s) else { return nil }
        return String(s[r])
    }
}
