import Foundation
import SwiftSoup

/// Egy oldal váza hibakereséshez: elemek, osztályok és azonosítók. Szöveg, hivatkozás, szám és attribútumérték nem marad benne.
public enum PageStructure {
    /// Csak ezek az előre ismert, személytelen feliratok ismerhetők fel a vázban.
    private static let labels = ["arány", "ratio", "név", "felhasználónév", "felhasználói név", "nick", "profil"] + Parser.hitRunLabels.map { $0.lowercased() }
    private static let pages = ["profile.php", "hitnrun.php", "torrents.php", "index.php", "login.php", "exit.php"]
    /// Az oldal saját osztálynevei, ezek akkor is maradhatnak, ha szóként is szerepelnek a szövegben.
    private static let known = ["hnr_", "box_", "torrent_", "profil_", "infobar", "inforbar", "infosav", "fobox_", "lista_", "menu_", "dt", "dd"]

    private static let tags: Set<String> = Set("""
        body div span p a b i u s em strong small big font center br hr img ul ol li dl dt dd table thead tbody tfoot tr td th caption
        h1 h2 h3 h4 h5 h6 form input button select label fieldset legend nav header footer section article aside main nobr pre code sup sub iframe
        """.split(whereSeparator: \.isWhitespace).map(String.init))

    public static func outline(_ html: String, names: [String] = []) throws -> String {
        let doc = try SwiftSoup.parse(html, Parser.base)
        var words = Set<String>()
        func collect(_ s: String) {
            for w in s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).split(whereSeparator: { !$0.isLetter && !$0.isNumber }) where w.count > 2 { words.insert(String(w)) }
        }
        collect(try doc.text())
        for e in try doc.select("*").array() {
            for a in e.getAttributes()?.asList() ?? [] where !["class", "id", "style", "type"].contains(a.getKey().lowercased()) { collect(a.getValue()) }
        }
        let names = names.map { $0.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil) }.filter { !$0.isEmpty }

        /// Név, kulcs vagy sorszám osztálynévben és azonosítóban is lehet.
        func safe(_ token: String) -> String {
            let t = token.lowercased()
            guard t.range(of: "\\A[a-z][a-z0-9_-]{0,39}\\z", options: .regularExpression) != nil, !names.contains(where: t.contains) else { return "…" }
            let isKnown = known.contains { $0.hasSuffix("_") || $0.count > 2 ? t.hasPrefix($0) : t == $0 }
            let parts = t.split(whereSeparator: { "_-".contains($0) }).map(String.init)
            for (i, p) in parts.enumerated() {
                // Betűk és számok keveréke kulcs vagy név is lehet; a végén lévő egy-két jegy viszont csak sorszám.
                if p.range(of: "\\A([a-z]*[0-9]{0,2}|[0-9]+)\\z", options: .regularExpression) == nil { return "…" }
                if words.contains(p), !(isKnown && i == 0), !(isKnown && Self.siteWords.contains(p)) { return "…" }
            }
            return token.replacingOccurrences(of: "[0-9]+", with: "#", options: .regularExpression)
        }

        func placeholder(_ s: String) -> String? {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !t.isEmpty else { return nil }
            let label = t.replacingOccurrences(of: "[’`´‘]", with: "'", options: .regularExpression).trimmingCharacters(in: CharacterSet(charactersIn: ": "))
            if labels.contains(label) { return "{felirat: \(label)}" }
            return t.contains(where: \.isNumber) ? "{szám vagy szöveg}" : "{szöveg}"
        }

        func attribute(_ key: String, _ value: String) -> String? {
            let k = key.lowercased()
            guard k.range(of: "\\A[a-z-]{1,20}\\z", options: .regularExpression) != nil, !k.hasPrefix("data-") else { return nil }
            if k == "href", let page = pages.first(where: { value.contains($0) }) { return "href={\(page)\(value.contains("id=") ? " + azonosító" : "")}" }
            if k == "src", value.lowercased().contains("avatar") { return "src={avatar}" }
            return ["href", "src", "title", "alt", "onclick", "onmouseover", "name", "value"].contains(k) ? "\(k)={…}" : nil
        }

        func lines(_ node: Node, _ depth: Int) -> [String] {
            let pad = String(repeating: "  ", count: min(depth, 40))
            if let t = node as? TextNode { return placeholder(t.text()).map { [pad + $0] } ?? [] }
            guard let e = node as? Element else { return [] }
            let tag = e.tagName().lowercased()
            // Csak szabványos elem: a kitalált elemnév is hordozhat adatot. A szkript, a stílus és a szövegmező tartalma kimarad.
            guard tags.contains(tag) else { return [] }
            var line = pad + tag
            let id = e.id()
            if !id.isEmpty { line += "#" + safe(id) }
            for c in ((try? e.className()) ?? "").split(separator: " ") { line += "." + safe(String(c)) }
            let extra = (e.getAttributes()?.asList() ?? []).filter { !["class", "id"].contains($0.getKey().lowercased()) }.compactMap { attribute($0.getKey(), $0.getValue()) }
            if !extra.isEmpty { line += " [" + extra.joined(separator: " ") + "]" }
            var out = [line], last: [String]?
            for child in e.getChildNodes() {
                let block = lines(child, depth + 1)
                guard !block.isEmpty else { continue }
                // A darabszám is adat, ezért csak az ismétlődés ténye látszik.
                if block == last {
                    if out.last != pad + "  (ismétlődik)" { out.append(pad + "  (ismétlődik)") }
                } else {
                    out += block
                    last = block
                }
            }
            return out
        }
        guard let body = doc.body() else { return "" }
        return lines(body, 0).joined(separator: "\n")
    }

    /// Az ismert osztálynevek második fele az oldal szövegében is előfordulhat.
    private static let siteWords: Set<String> = ["torrent", "txt", "all", "tratio", "tseed", "tup", "tdown", "tstart", "tlastactive", "ttimespent", "title", "img", "jobb", "bal", "elso", "masodik", "fej", "tartalom", "link", "meret", "feltolto", "feltoltve"]
}
