import Foundation

/// Egy film, vagy egy sorozat egy évada a borítórácsban.
public struct Tile: Identifiable, Equatable, Sendable {
    public let id: String
    public var torrents: [Torrent]
    public var first: Torrent { torrents[0] }
}

public enum Grouping {
    /// A már betöltött torrenteket vonja össze, az első előfordulás sorrendjében.
    public static func tiles(_ torrents: [Torrent]) -> [Tile] {
        var index: [String: Int] = [:], out: [Tile] = []
        for t in torrents {
            let key = key(for: t)
            if let i = index[key] { out[i].torrents.append(t) } else {
                index[key] = out.count
                out.append(Tile(id: key, torrents: [t]))
            }
        }
        return out
    }

    static func key(for t: Torrent) -> String {
        guard t.isVideo else { return "torrent:\(t.id)" }
        let season = t.seasons.map { "|s\($0.lowerBound)-\($0.upperBound)" } ?? ""
        if let imdb = t.imdbID { return imdb + season }
        // Év nélkül két azonos című film összekeveredhetne, ezért az külön csempe marad.
        guard let year = t.releaseYear.map(String.init) ?? (t.seasons == nil ? nil : "") else { return "torrent:\(t.id)" }
        return "\(titleKey(t.readableTitle))|\(year)\(season)"
    }

    /// Összehasonlításhoz: kisbetű, ékezetek és írásjelek nélkül.
    static func titleKey(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "hu"))
            .filter { $0.isLetter || $0.isNumber }
    }
}

/// Egy film vagy évad további kiadásainak keresése.
public struct ReleaseSearch: Equatable, Sendable {
    public private(set) var query: Query
    let imdbID: String?
    let titleKeys: Set<String>
    let year: Int?
    let seasons: ClosedRange<Int>?
    /// TMDB-ről indított keresésnél azonosító nélküli kiadásnál a címnek és az évnek is egyeznie kell.
    var exactTitle = false
    /// Sorozatnál az évet a keresés nem követeli meg, a biztos egyezés igen.
    var filmYear: Int?
    /// Csak az ezt a részt tartalmazó kiadások kellenek, akár egész évad.
    var episode: Episode?

    /// nil, ha nincs mire keresni (nem film vagy sorozat).
    public init?(for t: Torrent, imdbID: String? = nil) {
        guard t.isVideo else { return nil }
        self.imdbID = imdbID ?? t.imdbID
        year = t.anyYear
        seasons = t.seasons
        let original = ReleaseInfo.headline(title: t.title, altTitle: "").title
        titleKeys = t.titleKeys
        var q = Query()
        q.sort = .seeders
        if let id = self.imdbID {
            q.text = id
            q.field = .imdb
        } else {
            // Sorozatnál az évad azonosít, az évszám sok kiadás nevéből hiányzik.
            q.text = seasons == nil ? [original, year.map(String.init)].compactMap { $0 }.joined(separator: " ") : original
        }
        query = q
    }

    /// Egy TMDB-n talált film vagy sorozat keresései, sorrendben: IMDb-azonosító, magyar cím, eredeti cím.
    public static func searches(for film: TMDB.Film, imdbID: String?) -> [ReleaseSearch] {
        var out: [ReleaseSearch] = []
        if let imdbID { out.append(ReleaseSearch(film, imdbID: imdbID, text: imdbID, field: .imdb)) }
        for title in [film.title, film.originalTitle] {
            // Az aposztróf a release nevekből kimarad, a többi írásjel helyén pont van.
            let words = title.filter { !"'’".contains($0) }.split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
            guard words.unicodeScalars.contains(where: { $0.properties.isAlphabetic && $0.value < 0x250 || ("0"..."9").contains($0) }) else { continue }
            let year = film.series ? nil : film.year.map(String.init)
            let s = ReleaseSearch(film, imdbID: imdbID, text: [words, year].compactMap { $0 }.joined(separator: " "), field: .name)
            if !out.contains(s) { out.append(s) }
        }
        return out
    }

    /// A következő rész kiadásai: azonosítóval, majd a részre és az évadra név szerint.
    public static func searches(for film: TMDB.Film, imdbID: String?, episode e: Episode) -> [ReleaseSearch] {
        let all = searches(for: film, imdbID: imdbID), names = all.filter { $0.query.field == .name }
        return all.filter { $0.query.field == .imdb }.map { var s = $0; s.episode = e; return s }
            + [e.code, String(format: "S%02d", e.season)].flatMap { code in names.map { var s = $0; s.query.text += " " + code; s.episode = e; return s } }
    }

    private init(_ film: TMDB.Film, imdbID: String?, text: String, field: SearchField) {
        self.imdbID = imdbID
        titleKeys = Set([film.title, film.originalTitle].map(Grouping.titleKey)).subtracting([""])
        year = film.series ? nil : film.year
        filmYear = film.year
        seasons = nil
        exactTitle = true
        query = Query()
        query.sort = .seeders
        query.text = text
        query.field = field
    }

    /// Csak a látható film- és sorozatkategóriákban keres; ha semmi sincs elrejtve, a keresés változatlan.
    public func limited(to settings: CategorySettings) -> ReleaseSearch {
        var s = self
        let types = settings.searchTypes(for: Category.all.id)
        s.query.types = types == Category.all.types ? types : types.filter { Category.videoTypes.contains($0) }
        return s
    }

    /// Biztosan ez a film-e: az értesítéshez csak cím és év nélkül egyező kiadás nem elég.
    public func confirms(_ t: Torrent) -> Bool {
        guard matches(t) else { return false }
        if query.field == .imdb || (imdbID != nil && t.imdbID == imdbID) { return true }
        return filmYear != nil && t.anyYear == filmYear
    }

    public func matches(_ t: Torrent) -> Bool {
        guard t.isVideo else { return false }
        if let e = episode {
            guard let s = t.seasons, s.contains(e.season) else { return false }
            if s.count == 1, let parts = ReleaseInfo.episodes(in: t.title), !parts.contains(e.number) { return false }
        }
        if exactTitle {
            if let imdbID, let other = t.imdbID { return other == imdbID }
            // Ha az azonosítóra jött találatként, az évszám a névből hiányozhat.
            let sameYear = year == nil || t.anyYear == year || (query.field == .imdb && t.anyYear == nil)
            return sameYear && !titleKeys.isDisjoint(with: t.titleKeys)
        }
        if let seasons {
            guard let other = t.seasons, other.overlaps(seasons) else { return false }
        }
        if let imdbID { return t.imdbID == nil || t.imdbID == imdbID }
        // A címkeresés rokon címeket is hoz: ha van év, annak egyeznie kell, különben a teljes címnek.
        if seasons == nil, let year { return t.anyYear == year }
        return !titleKeys.isDisjoint(with: t.titleKeys)
    }
}
