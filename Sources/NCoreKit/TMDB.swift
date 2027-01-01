import Foundation

/// A TMDB-kérések összeállítása és a válaszok értelmezése, hálózat nélkül.
public enum TMDB {
    public enum CoverMode: String, CaseIterable, Sendable {
        case off, missing, always
        public var label: String {
            switch self {
            case .off: "Kikapcsolva"
            case .missing: "Csak a hiányzóknál"
            case .always: "Mindig"
            }
        }
    }

    public struct Info: Codable, Equatable, Sendable {
        public var poster: String?
        public var overview: String?
        /// Az azonosítóhoz tartozó film, hogy az előzeteshez ne kelljen újra megkeresni.
        var film: Film?
        public init(poster: String? = nil, overview: String? = nil) {
            self.poster = poster
            self.overview = overview
        }
        /// A megjelenített magassághoz illő borító, utána a kisebb tartaléknak.
        public func posterURLs(pixels: Int) -> [URL] { poster.map { TMDB.posterURLs($0, pixels: pixels) } ?? [] }
        public var isEmpty: Bool { poster == nil && overview == nil }
    }

    public static func posterURLs(_ poster: String, pixels: Int) -> [URL] {
        let sizes = pixels <= 768 ? ["w500"] : pixels <= 1024 ? ["w780", "w500"] : ["original", "w780", "w500"]
        return sizes.compactMap { URL(string: "https://image.tmdb.org/t/p/\($0)\(poster)") }
    }

    /// Egy film vagy sorozat a TMDB listáiból.
    public struct Film: Codable, Identifiable, Hashable, Sendable {
        public let number: Int
        public let series: Bool
        public var title: String
        public var originalTitle: String
        public var year: Int?
        public var poster: String?
        /// A TMDB felhasználóinak átlagpontszáma.
        public var score: Double?
        /// Az eredeti nyelv kódja.
        public var language: String?
        public var id: String { "\(series ? "tv" : "movie"):\(number)" }
        var path: String { "/\(series ? "tv" : "movie")/\(number)" }

        /// Csak a kereséshez: egy sorozat a saját azonosítóiból, TMDB-adat nélkül.
        public init(_ ids: MediaIDs) {
            self.init(number: ids.tmdb ?? 0, series: true, title: ids.title, originalTitle: ids.titles.last ?? "", year: ids.year, poster: nil, score: nil, language: nil)
        }
        init(number: Int, series: Bool, title: String, originalTitle: String, year: Int? = nil, poster: String? = nil, score: Double? = nil, language: String? = nil) {
            (self.number, self.series, self.title, self.originalTitle) = (number, series, title, originalTitle)
            (self.year, self.poster, self.score, self.language) = (year, poster, score, language)
        }
    }

    public struct FilmPage: Equatable, Sendable {
        public var films: [Film]
        public var pages: Int
    }

    /// Cím szerinti keresés, csak ha nincs IMDb-azonosító, de van év.
    public struct TitleSearch: Hashable, Sendable {
        public let title: String
        public let year: Int
        public let series: Bool
        let keys: Set<String>

        public init?(_ t: Torrent) {
            guard t.isVideo, let year = t.anyYear else { return nil }
            self.year = year
            title = ReleaseInfo.headline(title: t.title, altTitle: "").title
            series = t.isSeries
            keys = t.titleKeys
        }
    }

    private struct Results: Decodable {
        struct Item: Decodable {
            var title: String?, name: String?, original_title: String?, original_name: String?
            var id: Int?, adult: Bool?, original_language: String?, vote_average: Double?
            var poster_path: String?, overview: String?, release_date: String?, first_air_date: String?
        }
        var results: [Item]?, movie_results: [Item]?, tv_results: [Item]?
        var total_pages: Int?, imdb_id: String?
    }

    /// A v4 token hosszú JWT, fejlécben megy; a v3 kulcs csak a címben adható át.
    public static func request(_ path: String, _ params: [(String, String)], key: String) -> URLRequest {
        let v4 = key.contains(".")
        var c = URLComponents(string: "https://api.themoviedb.org/3" + path)!
        c.queryItems = (params + (v4 ? [] : [("api_key", key)])).map { URLQueryItem(name: $0.0, value: $0.1) }
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        var r = URLRequest(url: c.url!, timeoutInterval: 20)
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        if v4 { r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        return r
    }

    public static func find(_ imdbID: String, hungarian: Bool, key: String) -> URLRequest {
        request("/find/\(imdbID)", [("external_source", "imdb_id")] + (hungarian ? [("language", "hu-HU")] : []), key: key)
    }

    public static func search(_ s: TitleSearch, key: String) -> URLRequest {
        request(s.series ? "/search/tv" : "/search/movie",
                [("query", s.title), (s.series ? "first_air_date_year" : "primary_release_year", String(s.year)),
                 ("language", "hu-HU"), ("include_adult", "false")], key: key)
    }

    static func popular(page: Int, key: String) -> URLRequest {
        request("/movie/popular", [("language", "hu-HU"), ("page", String(page))], key: key)
    }

    static func related(_ film: Film, _ list: String, key: String) -> URLRequest {
        request("\(film.path)/\(list)", [("language", "hu-HU")], key: key)
    }

    static func externalIDs(_ film: Film, key: String) -> URLRequest { request("\(film.path)/external_ids", [], key: key) }

    struct Season: Codable { var overview: String? }

    static func season(_ film: Film, _ number: Int, key: String) -> URLRequest {
        request("\(film.path)/season/\(number)", [("language", "hu-HU")], key: key)
    }

    static func parseSeason(_ data: Data) throws -> Season {
        let text = try JSONDecoder().decode(Season.self, from: data).overview?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return Season(overview: text.isEmpty ? nil : text)
    }

    /// Egy sorozat évadai; a 0. évad (különkiadások) kimarad.
    public struct SeriesInfo: Codable, Equatable, Sendable {
        public var film: Film
        public var seasons: [Int]
        /// Az utolsó leadott rész.
        public var lastAired: Episode?
        /// A következő bejelentett rész.
        public var coming: EpisodeInfo?
        /// Véget ért vagy elkaszálták.
        public var ended = false
    }

    public struct EpisodeInfo: Codable, Equatable, Sendable {
        public var season: Int
        public var number: Int
        public var name: String
        public var aired: Day?
        public init(season: Int, number: Int, name: String, aired: Day?) { (self.season, self.number, self.name, self.aired) = (season, number, name, aired) }
    }

    static func series(_ number: Int, key: String) -> URLRequest { request("/tv/\(number)", [("language", "hu-HU")], key: key) }
    static func season(_ series: Int, _ number: Int, key: String) -> URLRequest { request("/tv/\(series)/season/\(number)", [("language", "hu-HU")], key: key) }

    static func parseSeries(_ data: Data) throws -> SeriesInfo {
        struct Raw: Decodable {
            struct Season: Decodable { var season_number: Int? }
            struct Last: Decodable { var season_number: Int?; var episode_number: Int?; var name: String?; var air_date: String? }
            var seasons: [Season]?, last_episode_to_air: Last?, next_episode_to_air: Last?, status: String?
        }
        let r = try JSONDecoder().decode(Raw.self, from: data)
        guard let film = try parseFilm(data, series: true) else { throw TMDBError.missing }
        let last = r.last_episode_to_air.flatMap { l in l.season_number.flatMap { s in l.episode_number.map { Episode(s, $0) } } }
        return SeriesInfo(film: film, seasons: (r.seasons ?? []).compactMap(\.season_number).filter { $0 > 0 }.sorted(), lastAired: last,
                          coming: r.next_episode_to_air.flatMap { n in n.season_number.flatMap { s in n.episode_number.map { EpisodeInfo(season: s, number: $0, name: n.name ?? "", aired: n.air_date.flatMap { Day($0) }) } } },
                          ended: ["Ended", "Canceled"].contains(r.status ?? ""))
    }

    static func parseEpisodes(_ data: Data, season: Int) throws -> [EpisodeInfo] {
        struct Raw: Decodable { struct Item: Decodable { var episode_number: Int?; var name: String?; var air_date: String? }; var episodes: [Item]? }
        return (try JSONDecoder().decode(Raw.self, from: data).episodes ?? []).compactMap { e in
            e.episode_number.map { EpisodeInfo(season: season, number: $0, name: e.name ?? "", aired: e.air_date.flatMap { Day($0) }) }
        }
    }

    static func parseFilms(_ data: Data, series: Bool) throws -> FilmPage {
        let r = try JSONDecoder().decode(Results.self, from: data)
        return FilmPage(films: (r.results ?? []).compactMap { film($0, series: series) }, pages: r.total_pages ?? 1)
    }

    /// Az IMDb-azonosítóhoz tartozó film vagy sorozat a TMDB-n.
    static func parseFoundFilm(_ data: Data) throws -> Film? {
        let r = try JSONDecoder().decode(Results.self, from: data)
        return r.movie_results?.first.flatMap { film($0, series: false) } ?? r.tv_results?.first.flatMap { film($0, series: true) }
    }

    static func parseFilm(_ data: Data, series: Bool) throws -> Film? {
        film(try JSONDecoder().decode(Results.Item.self, from: data), series: series)
    }

    static func parseIMDbID(_ data: Data) throws -> String? {
        let id = try JSONDecoder().decode(Results.self, from: data).imdb_id ?? ""
        return id.range(of: "^tt[0-9]+$", options: .regularExpression) == nil ? nil : id
    }

    private static func film(_ i: Results.Item, series: Bool) -> Film? {
        let original = i.original_title ?? i.original_name ?? ""
        guard let id = i.id, i.adult != true, let title = [i.title, i.name, original].compactMap({ $0 }).first(where: { !$0.isEmpty }) else { return nil }
        return Film(number: id, series: series, title: title, originalTitle: original,
                    year: Int((i.release_date ?? i.first_air_date ?? "").prefix(4)), poster: i.poster_path,
                    score: i.vote_average.flatMap { $0 > 0 ? $0 : nil }, language: i.original_language)
    }

    public static func parseFind(_ data: Data) throws -> Info {
        let r = try JSONDecoder().decode(Results.self, from: data)
        guard let item = r.movie_results?.first ?? r.tv_results?.first else { return Info() }
        var info = info(item)
        info.film = film(item, series: r.movie_results?.first == nil)
        return info
    }

    /// Csak pontosan egyező évet és címet fogad el: rossz borítónál jobb, ha nincs.
    public static func parseSearch(_ data: Data, for s: TitleSearch) throws -> Info {
        let r = try JSONDecoder().decode(Results.self, from: data)
        let hit = r.results?.first { i in
            (i.release_date ?? i.first_air_date ?? "").hasPrefix("\(s.year)-")
                && [i.title, i.name, i.original_title, i.original_name].compactMap { $0 }
                    .contains { s.keys.contains(Grouping.titleKey($0)) }
        }
        return Info(poster: hit?.poster_path)
    }

    private static func info(_ i: Results.Item) -> Info {
        let text = i.overview?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return Info(poster: i.poster_path, overview: text.isEmpty ? nil : text)
    }
}
