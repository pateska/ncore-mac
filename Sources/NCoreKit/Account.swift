import Foundation
import SwiftSoup

/// A fiók adatai. Ami az oldalakról nem olvasható ki biztosan, az nil marad.
public struct Account: Equatable, Sendable {
    public var name: String?
    public var ratio: String?
    public var picture: URL?
    public init(name: String? = nil, ratio: String? = nil, picture: URL? = nil) {
        (self.name, self.ratio, self.picture) = (name, ratio, picture)
    }
    public func filled(from other: Account) -> Account {
        Account(name: name ?? other.name, ratio: ratio ?? other.ratio, picture: picture ?? other.picture)
    }
}

/// A hit'n'run oldal egy sora.
public struct HitRun: Identifiable, Equatable, Sendable {
    public let id: String
    public var title = ""
    public var started = "", lastActive = "", status = "", uploaded = "", downloaded = "", remaining = "", ratio = ""

    /// A hátralévő idő percben; nil, ha nincs kiírva vagy nem érthető.
    public var minutes: Int? { Self.minutes(remaining) }

    /// Kell-e még seedelni. Az nCore-on a kötelezettség az 1,0-s aránnyal vagy a seedelési idővel teljesül,
    /// ezért csak az tartozik, aminél van hátra idő, és az aránya még kisebb egynél.
    /// Az érthetetlen, de számot tartalmazó idő is tartozásnak számít: jobb fölöslegesen szólni, mint hallgatni.
    public var owes: Bool {
        if let r = Parser.number(ratio), r >= 1 { return false }
        if let m = minutes { return m > 0 }
        return remaining.contains(where: \.isNumber) && !remaining.hasPrefix("-")
    }

    /// A részletek megnyitásához; a típust csak a torrent saját oldala árulja el.
    public func torrent(type: String?) -> Torrent {
        var t = Torrent(id: id)
        t.title = title
        t.type = type ?? ""
        t.derive()
        return t
    }

    static func minutes(_ s: String) -> Int? {
        let t = s.lowercased().trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("-"), t.contains(where: \.isNumber) { return 0 }
        let units: [String: Int] = ["hónap": 43200, "hét": 10080, "nap": 1440, "n": 1440, "óra": 60, "ó": 60, "h": 60, "perc": 1, "p": 1, "mp": 0]
        guard let re = try? NSRegularExpression(pattern: "([0-9]+)\\s*(\\p{L}+)") else { return nil }
        var total = 0, found = false
        for m in re.matches(in: t, range: NSRange(t.startIndex..., in: t)) {
            guard let n = Range(m.range(at: 1), in: t).flatMap({ Int(t[$0]) }), n < 100_000,
                  let unit = Range(m.range(at: 2), in: t).flatMap({ units[String(t[$0])] }) else { return nil }
            // Egy percnél rövidebb idő is hátralévő idő.
            total += unit == 0 ? min(n, 1) : n * unit
            found = true
        }
        return found ? total : nil
    }
}

public struct HitRunPage: Equatable, Sendable {
    /// Az oldal összesítő számai a saját címkéikkel.
    public var summary: [InfoRow] = []
    public var torrents: [HitRun] = []
    /// Ami még seedelésre vár, a legsürgetőbb (a legtöbb hátralévő idejű) elöl.
    public var owing: [HitRun] {
        torrents.filter(\.owes).enumerated().sorted { ($0.element.minutes ?? .max, $1.offset) > ($1.element.minutes ?? .max, $0.offset) }.map(\.element)
    }
    public init() {}
}

extension Parser {
    static func number(_ s: String) -> Double? {
        firstMatch("^([0-9]{1,6}(?:[.,][0-9]{1,4})?)$", in: s.trimmingCharacters(in: .whitespaces)).flatMap { Double($0.replacingOccurrences(of: ",", with: ".")) }
    }

    private static func normal(_ s: String) -> String {
        s.replacingOccurrences(of: "[’`´‘]", with: "'", options: .regularExpression).replacingOccurrences(of: "\u{a0}", with: " ")
            .lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ": \n\t"))
    }

    /// Egy címke értéke, bárhol legyen az oldalon: a címkével egy elemben, közvetlenül utána, vagy a következő elemben.
    static func value(_ doc: Element, _ label: String, where fits: (String) -> Bool = { _ in true }) throws -> String? {
        for e in try doc.select("*").array() {
            let own = e.ownText()
            guard own.count < 200, normal(own).hasPrefix(normal(label)), try !insideRow(e) else { continue }
            let rest = String(normal(own).dropFirst(normal(label).count))
            if rest.isEmpty {
                if let t = (e.nextSibling() as? TextNode)?.text().trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { if fits(t) { return t }; continue }
                // A gyerek elemben lévő érték: „Arány: <b>2,41</b>”.
                let inner = try e.children().text()
                if !inner.isEmpty { if fits(inner) { return inner }; continue }
                if let next = try e.nextElementSibling()?.text(), !next.isEmpty, fits(next) { return next }
            } else if let first = rest.first, first == ":" || first == " " {
                let v = rest.trimmingCharacters(in: CharacterSet(charactersIn: ": "))
                if fits(v) { return v }
            }
        }
        return nil
    }

    /// A torrentek sorai mások nevét és adatát is tartalmazhatják.
    private static func insideRow(_ e: Element) throws -> Bool {
        e.hasClass("box_torrent") || e.parents().array().contains { $0.hasClass("box_torrent") }
    }

    private static let generic: Set<String> = ["profil", "profilom", "saját profil", "adatlap", "adatlapom", "beállítások", "felhasználó", "fiók", "fiókom", "kilépés", "tovább", "szerkesztés"]
    static func userName(_ s: String?) -> String? {
        guard let s = s?.trimmingCharacters(in: .whitespacesAndNewlines), (2...32).contains(s.count), !generic.contains(s.lowercased()),
              !s.contains(where: { $0.isWhitespace || ":/<>".contains($0) }), s.contains(where: \.isLetter) else { return nil }
        return s
    }

    /// Bármelyik bejelentkezett oldal fejlécéből. Két lehetséges névnél egyik sem biztos.
    public static func account(_ html: String) -> Account { (try? SwiftSoup.parse(html, base)).map(account) ?? Account() }

    static func account(_ doc: Document) -> Account {
        var a = Account()
        if let links = try? doc.select("a[href*=profile.php]").array().filter({ try !insideRow($0) }) {
            // Az azonosító nélküli hivatkozás a saját profil; más felhasználóé mindig azonosítóval van.
            let own = links.filter { (try? $0.attr("href"))?.contains("id=") == false }
            for group in [own, links] where a.name == nil {
                let names = Set(group.compactMap { userName(try? $0.text()) })
                if names.count == 1 { a.name = names.first }
            }
        }
        a.ratio = ratio(in: doc)
        return a
    }

    private static func ratio(in doc: Document) -> String? {
        for label in ["Arány", "Arányod", "Feltöltési arány", "Ratio"] {
            // „Arány szerint” rendezés is lehet az oldalon, ezért csak szám jó.
            func first(_ s: String) -> String { String(s.split(separator: " ").first ?? "") }
            if let v = (try? value(doc, label, where: { number(first($0)) != nil || first($0) == "∞" })) ?? nil {
                return first(v).replacingOccurrences(of: ".", with: ",")
            }
        }
        return nil
    }

    public static func profile(_ html: String) -> Account {
        guard let doc = try? SwiftSoup.parse(html, base) else { return Account() }
        var a = account(doc)
        for label in ["Felhasználónév", "Felhasználói név", "Becenév", "Nick", "Név"] where a.name == nil {
            a.name = userName((try? value(doc, label, where: { userName($0) != nil })) ?? nil)
        }
        for img in (try? doc.select("img[src*=avatar]").array()) ?? [] where a.picture == nil {
            guard let src = try? img.attr("src"), !["noavatar", "no_avatar", "no-avatar", "default"].contains(where: src.lowercased().contains) else { continue }
            a.picture = webURL(src)
        }
        return a
    }

    static let hitRunLabels = ["Lehetséges hit'n'runok száma", "Hit'n'runolható torrentek száma", "Hit'n'runolt hónapok száma", "Hit'n'runolt torrentek száma"]

    public static func hitRuns(_ html: String) throws -> HitRunPage {
        let doc = try SwiftSoup.parse(html, base)
        var page = HitRunPage()
        for label in hitRunLabels {
            if let v = try value(doc, label), v.count < 40 { page.summary.append(InfoRow(label: label, value: v, url: nil)) }
        }
        let rows = try doc.select(".hnr_all, .hnr_all2").array()
        for row in rows {
            guard let link = try row.select("a[onclick*=torrent(], a[href*=id=]").first(),
                  let id = try firstMatch("torrent\\(\\s*'?([0-9]+)", in: link.attr("onclick")) ?? firstMatch("[?&]id=([0-9]+)", in: link.attr("href")),
                  !page.torrents.contains(where: { $0.id == id }) else { continue }
            func text(_ css: String) throws -> String { try row.select(css).first()?.text().trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
            var t = HitRun(id: id)
            t.title = try link.attr("title")
            if t.title.isEmpty { t.title = try link.text() }
            t.started = try text(".hnr_tstart")
            t.lastActive = try text(".hnr_tlastactive")
            t.status = try text(".hnr_tseed")
            t.uploaded = try text(".hnr_tup")
            t.downloaded = try text(".hnr_tdown")
            t.remaining = try text(".hnr_ttimespent")
            t.ratio = try text(".hnr_tratio")
            page.torrents.append(t)
        }
        // Ismeretlen oldalból nem következik, hogy nincs tartozás.
        if page.torrents.isEmpty, !rows.isEmpty || page.summary.isEmpty { throw NCoreError.unexpectedPage }
        return page
    }
}
