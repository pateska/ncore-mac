import Foundation

/// A Felfedezés szűrői. A műfajok azonosítói filmnél és sorozatnál mások, ezért külön választhatók.
public struct DiscoverFilter: Codable, Equatable, Sendable {
    public enum Sort: String, Codable, CaseIterable, Sendable {
        case popularity, score, release
        public var label: String {
            switch self {
            case .popularity: "Népszerűség"
            case .score: "Pontszám"
            case .release: "Megjelenés"
            }
        }
    }
    public enum Runtime: String, Codable, CaseIterable, Sendable {
        case short, medium, long
        func minutes(series: Bool) -> ClosedRange<Int> {
            switch self {
            // Az ismeretlen hossz nullaként szerepel, az nem rövid film.
            case .short: series ? 1...30 : 1...90
            case .medium: series ? 30...60 : 90...120
            case .long: series ? 60...1000 : 120...1000
            }
        }
        public func label(series: Bool) -> String {
            let m = minutes(series: series)
            switch self {
            case .short: return "Legfeljebb \(m.upperBound) perc"
            case .medium: return "\(m.lowerBound)–\(m.upperBound) perc"
            case .long: return "Legalább \(m.lowerBound) perc"
            }
        }
    }

    public var series = false
    public var country: String?
    public var language: String?
    public var filmGenres: Set<Int> = []
    public var seriesGenres: Set<Int> = []
    public var fromYear: Int?
    public var toYear: Int?
    public var minimumScore: Int?
    public var runtime: Runtime?
    public var sort = Sort.popularity
    public init() {}

    public var genres: Set<Int> {
        get { series ? seriesGenres : filmGenres }
        set { if series { seriesGenres = newValue } else { filmGenres = newValue } }
    }
    /// Van-e mit alaphelyzetbe állítani; a film–sorozat váltó nem szűrő.
    public var isDefault: Bool { cleared == self }
    public var cleared: DiscoverFilter { var f = DiscoverFilter(); f.series = series; return f }
    /// A pontszám szerinti sorrend elejére különben pár szavazatos filmek kerülnének.
    static let fewestVotes = 200

    func parameters(today: Day) -> [(String, String)] {
        let date = series ? "first_air_date" : "primary_release_date"
        var p = [("language", "hu-HU"), ("include_adult", "false")]
        if let country { p.append(("with_origin_country", country)) }
        if let language { p.append(("with_original_language", language)) }
        // Vesszővel mindegyik műfajnak illenie kell.
        if !genres.isEmpty { p.append(("with_genres", genres.sorted().map(String.init).joined(separator: ","))) }
        // Fordítva megadott évek is értelmes időszakot adnak.
        var from = fromYear, to = toYear
        if let a = from, let b = to, a > b { (from, to) = (b, a) }
        if let from { p.append(("\(date).gte", "\(from)-01-01")) }
        if sort == .release, to.map({ $0 >= today.year }) ?? true, from.map({ $0 <= today.year }) ?? true {
            // A legfrissebbek elején különben évekkel későbbre bejelentett címek lennének.
            p.append(("\(date).lte", today.iso))
        } else if let to { p.append(("\(date).lte", "\(to)-12-31")) }
        if let minimumScore { p.append(("vote_average.gte", String(minimumScore))) }
        if sort == .score { p.append(("vote_count.gte", String(Self.fewestVotes))) }
        if let runtime {
            let m = runtime.minutes(series: series)
            p.append(("with_runtime.gte", String(m.lowerBound)))
            if runtime != .long { p.append(("with_runtime.lte", String(m.upperBound))) }
        }
        p.append(("sort_by", sort == .score ? "vote_average.desc" : sort == .release ? "\(date).desc" : "popularity.desc"))
        return p
    }
}

/// Egy lekérés: cím szerint vagy a szűrőkkel. Címnél a TMDB a szűrőket nem ismeri.
public enum DiscoverRequest: Equatable, Sendable {
    case title(String, series: Bool), filter(DiscoverFilter)
    public init(text: String, filter: DiscoverFilter) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        self = t.isEmpty ? .filter(filter) : .title(t, series: filter.series)
    }
    var series: Bool {
        switch self {
        case .title(_, let s): s
        case .filter(let f): f.series
        }
    }
}

public struct Genre: Identifiable, Codable, Hashable, Sendable {
    public let id: Int
    public var name: String
    public init(id: Int, name: String) { (self.id, self.name) = (id, name) }
}

extension TMDB {
    static func discover(_ r: DiscoverRequest, page: Int, today: Day, key: String) -> URLRequest {
        switch r {
        case .title(let text, let series):
            request(series ? "/search/tv" : "/search/movie", [("query", text), ("language", "hu-HU"), ("include_adult", "false"), ("page", String(page))], key: key)
        case .filter(let f):
            request(f.series ? "/discover/tv" : "/discover/movie", f.parameters(today: today) + [("page", String(page))], key: key)
        }
    }

    static func genres(series: Bool, key: String) -> URLRequest { request("/genre/\(series ? "tv" : "movie")/list", [("language", "hu-HU")], key: key) }

    /// A sorozatok összevont műfajait a TMDB magyarul is angolul adja.
    private static let translated = [
        10759: "Akció és kaland", 10762: "Gyerek", 10763: "Hírek", 10764: "Valóságshow", 10765: "Sci-fi és fantasy",
        10766: "Szappanopera", 10767: "Beszélgetős műsor", 10768: "Háború és politika", 10770: "Tévéfilm",
    ]
    private static let english: Set<String> = ["Action & Adventure", "Kids", "News", "Reality", "Sci-Fi & Fantasy", "Soap", "Talk", "War & Politics", "TV Movie"]

    static func parseGenres(_ data: Data) throws -> [Genre] {
        struct Raw: Decodable { struct Item: Decodable { var id: Int; var name: String? }; var genres: [Item] }
        return try JSONDecoder().decode(Raw.self, from: data).genres.compactMap { g -> Genre? in
            let name = g.name?.trimmingCharacters(in: .whitespaces) ?? ""
            guard let n = name.isEmpty || english.contains(name) ? translated[g.id] ?? (name.isEmpty ? nil : name) : name else { return nil }
            return Genre(id: g.id, name: n.prefix(1).uppercased() + n.dropFirst())
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// Országok és nyelvek magyar neve a rendszer adataiból.
public enum HungarianNames {
    public struct Item: Identifiable, Hashable, Sendable { public let id: String; public let name: String }
    private static let locale = Locale(identifier: "hu")

    private static func items(_ codes: [String], _ name: (String) -> String?) -> [Item] {
        codes.compactMap { c in name(c).flatMap { n in n.lowercased() == c.lowercased() ? nil : Item(id: c, name: n.prefix(1).uppercased() + n.dropFirst()) } }
            .sorted { $0.name.compare($1.name, locale: locale) == .orderedAscending }
    }
    public static let countries = items(Locale.Region.isoRegions.map(\.identifier).filter { $0.count == 2 && $0.allSatisfy(\.isLetter) }) { locale.localizedString(forRegionCode: $0) }
    /// A TMDB kétbetűs nyelvkódokat használ.
    public static let languages = items(Locale.LanguageCode.isoLanguageCodes.map(\.identifier).filter { $0.count == 2 }) { locale.localizedString(forLanguageCode: $0) }
    /// Ezek a hosszú lista előtt is megtalálhatók.
    public static let commonCountries = pick(["US", "GB", "HU", "DE", "FR", "IT", "ES", "KR", "JP"], countries)
    public static let commonLanguages = pick(["en", "hu", "de", "fr", "it", "es", "ko", "ja"], languages)
    private static func pick(_ codes: [String], _ all: [Item]) -> [Item] { codes.compactMap { c in all.first { $0.id == c } } }
}
