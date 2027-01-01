import Foundation

public enum TMDBError: LocalizedError, Equatable {
    case noKey, badKey, failed, missing
    public var errorDescription: String? {
        switch self {
        case .noKey: "Nincs megadva TMDB-kulcs."
        case .badKey: "A TMDB nem fogadta el a kulcsot."
        case .failed: "A TMDB most nem érhető el."
        case .missing: "Ez a film már nincs a TMDB-n."
        }
    }
}

/// Egy lekérés adja a borítót és a leírást is; az eredményt és a hiányt is megjegyzi.
public actor TMDBClient {
    public typealias Transport = @Sendable (URLRequest) async throws -> (Data, Int)
    private struct Entry: Codable { var info: TMDB.Info; var expires: Date }
    private struct Response: Codable { var data: Data; var expires: Date }

    private let file: URL
    private let transport: Transport
    private var key: String?
    private var rejected = false
    private var cache: [String: Entry]
    /// A listák válaszai néhány óráig, külön fájlban.
    private let listFile: URL
    private var responses: [String: Response]
    /// Sok kérés közben nem írja ki mindig az egész fájlt.
    private var saving = true
    private var running: [String: Task<TMDB.Info, Error>] = [:]

    public init(file: URL, transport: @escaping Transport) {
        self.file = file
        self.transport = transport
        cache = (try? JSONDecoder().decode([String: Entry].self, from: Data(contentsOf: file))) ?? [:]
        listFile = file.deletingPathExtension().appendingPathExtension("listak.json")
        responses = (try? JSONDecoder().decode([String: Response].self, from: Data(contentsOf: listFile))) ?? [:]
        // A 0.7 közelgő filmjei még a régi szabállyal készültek.
        responses = responses.filter { !$0.key.hasPrefix("details|") && !$0.key.hasPrefix("discover|") }
    }

    public func setKey(_ k: String?) {
        key = k
        rejected = false
    }

    public func info(imdbID: String) async throws -> TMDB.Info {
        try await cached(imdbID) { [self] key in
            var info = try TMDB.parseFind(try await send(TMDB.find(imdbID, hungarian: true, key: key)))
            if info.poster == nil { info.poster = try TMDB.parseFind(try await send(TMDB.find(imdbID, hungarian: false, key: key))).poster }
            return info
        }
    }

    public func info(search s: TMDB.TitleSearch) async throws -> TMDB.Info {
        try await cached("q:\(s.series ? "tv" : "movie")|\(s.year)|\(s.keys.sorted().joined(separator: "|"))") { [self] key in
            try TMDB.parseSearch(try await send(TMDB.search(s, key: key)), for: s)
        }
    }

    /// A most népszerű filmek; `fresh` esetén a tárolt válasz helyett újat kér.
    public func popular(page: Int, fresh: Bool = false) async throws -> TMDB.FilmPage {
        try TMDB.parseFilms(try await response("popular|\(page)", hours: 6, fresh: fresh) { TMDB.popular(page: page, key: $0) }, series: false)
    }

    /// Az ajánlások jobban illenek, mint a kulcsszó alapú hasonlók, ezért az utóbbi csak tartalék.
    public func similar(imdbID: String) async throws -> [TMDB.Film] {
        guard let film = try await film(imdbID: imdbID) else { return [] }
        for list in ["recommendations", "similar"] {
            let data = try await response("\(list)|\(film.id)", hours: 24) { TMDB.related(film, list, key: $0) }
            let films = try TMDB.parseFilms(data, series: film.series).films.filter { $0.id != film.id }
            if !films.isEmpty { return films }
        }
        return []
    }

    /// A borító és a leírás kérése már tudhatja, melyik film ez.
    public func film(imdbID: String) async throws -> TMDB.Film? {
        if key != nil, let film = cache[imdbID].flatMap({ $0.expires > Date() ? $0.info.film : nil }) { return film }
        return try TMDB.parseFoundFilm(try await response("find|\(imdbID)", hours: 24 * 7) { TMDB.find(imdbID, hungarian: true, key: $0) })
    }

    /// Az előzetes címe. A film megkeresése közös a leírás lekérésével.
    public func trailer(imdbID: String) async throws -> URL? {
        var film = try await info(imdbID: imdbID).film
        // A korábbi változatok tárolt adataiban ez még nincs benne.
        if film == nil { film = try await self.film(imdbID: imdbID) }
        guard let film else { return nil }
        return try await trailer(of: film)
    }

    public func trailer(of film: TMDB.Film) async throws -> URL? {
        let d = try await details(of: film)
        // Filmeknél a több nyelvű videókérés nincs dokumentálva: ha csak magyart nézett, a többi nyelvet külön kérjük.
        if d.trailer != nil || film.series || d.otherVideos { return d.trailer }
        for language in [d.language, "en"].compactMap({ $0 }) where language != "hu" {
            let data = try await response("videos|\(film.id)|\(language)", hours: 6) { TMDB.videos(film, language: language, key: $0) }
            if let url = TMDB.trailer(try TMDB.parseVideos(data), original: d.language) { return url }
        }
        return nil
    }

    public func details(of film: TMDB.Film, fresh: Bool = false) async throws -> TMDB.Details {
        let data = try await response("film|\(film.id)", hours: 6, fresh: fresh) {
            TMDB.details(film, key: $0)
        } store: {
            // A teljes válasz nagy, csak a szükséges részét tárolja.
            try JSONEncoder().encode(TMDB.parseDetails($0, of: film))
        }
        return try JSONDecoder().decode(TMDB.Details.self, from: data)
    }

    /// Egy időszak digitális vagy fizikai megjelenései; régiónként a legnépszerűbb 40 film.
    public func upcoming(_ days: ClosedRange<Day>, today: Day, fresh: Bool = false) async throws -> [Upcoming] {
        saving = false
        defer { saving = true; save() }
        var films: [TMDB.Film] = []
        for region in TMDB.Release.regions {
            for page in 1...2 {
                let id = "upcoming|\(region)|\(days.lowerBound.iso)|\(days.upperBound.iso)|\(page)"
                let data = try await response(id, hours: 6, fresh: fresh) { TMDB.discover(days, region: region, page: page, key: $0) }
                let result = try TMDB.parseFilms(data, series: false)
                films += result.films.filter { f in !films.contains { $0.id == f.id } }
                if page >= result.pages { break }
            }
        }
        // Egyszerre legfeljebb három kérés fut.
        return try await withThrowingTaskGroup(of: Upcoming?.self) { group in
            var rest = films[...], out: [Upcoming] = []
            func start() {
                guard let film = rest.popFirst() else { return }
                group.addTask {
                    do { return Upcoming(try await self.details(of: film, fresh: fresh), today: today) } catch TMDBError.missing { return nil }
                }
            }
            for _ in 0..<3 { start() }
            while let u = try await group.next() {
                if let u { out.append(u) }
                start()
            }
            return out
        }
    }

    /// Egy évad magyar leírása; nil, ha nincs, vagy a TMDB nem ismeri az évadot.
    public func seasonOverview(of film: TMDB.Film, season: Int) async throws -> String? {
        guard film.series else { return nil }
        do {
            let data = try await response("season|\(film.id)|\(season)", hours: 24) { TMDB.season(film, season, key: $0) } store: {
                // A válaszban az összes rész benne van, ebből csak a leírás kell.
                try JSONEncoder().encode(TMDB.parseSeason($0))
            }
            return try JSONDecoder().decode(TMDB.Season.self, from: data).overview
        } catch TMDBError.missing { return nil }
    }

    /// Egy sorozat évadai és az utolsó leadott része.
    public func series(_ number: Int, fresh: Bool = false) async throws -> TMDB.SeriesInfo {
        let data = try await response("sorozat|\(number)", hours: 12, fresh: fresh) { TMDB.series(number, key: $0) } store: { try JSONEncoder().encode(TMDB.parseSeries($0)) }
        return try JSONDecoder().decode(TMDB.SeriesInfo.self, from: data)
    }

    public func episodes(series: Int, season: Int) async throws -> [TMDB.EpisodeInfo] {
        // A válaszban stáb és képek is vannak, csak a részek listáját tárolja.
        struct List: Codable { var episodes: [TMDB.EpisodeInfo] }
        let data = try await response("episodes|\(series)|\(season)", hours: 24) { TMDB.season(series, season, key: $0) } store: { try JSONEncoder().encode(List(episodes: TMDB.parseEpisodes($0, season: season))) }
        return try JSONDecoder().decode(List.self, from: data).episodes
    }

    /// A Felfedezés egy oldala. Sokféle szűrő és begépelt cím lehet, ezért ezek nem kerülnek a lemezre.
    public func discover(_ r: DiscoverRequest, page: Int, today: Day) async throws -> TMDB.FilmPage {
        guard let key else { throw TMDBError.noKey }
        guard !rejected else { throw TMDBError.badKey }
        let data = try await send(TMDB.discover(r, page: page, today: today, key: key))
        do { return try TMDB.parseFilms(data, series: r.series) } catch { throw TMDBError.failed }
    }

    public func genres(series: Bool) async throws -> [Genre] {
        try TMDB.parseGenres(try await response("genres|\(series ? "tv" : "movie")", hours: 24 * 7) { TMDB.genres(series: series, key: $0) })
    }

    public func imdbID(of film: TMDB.Film) async throws -> String? {
        try TMDB.parseIMDbID(try await response("ids|\(film.id)", hours: 24) { TMDB.externalIDs(film, key: $0) })
    }

    private func response(_ id: String, hours: Double, fresh: Bool = false, _ request: (String) -> URLRequest,
                          store: (Data) throws -> Data = { $0 }) async throws -> Data {
        guard let key else { throw TMDBError.noKey }
        if !fresh, let r = responses[id], r.expires > Date() { return r.data }
        guard !rejected else { throw TMDBError.badKey }
        let data = try await send(request(key))
        // Hibás válasz ne ragadjon be a gyorsítótárba.
        guard (try? JSONSerialization.jsonObject(with: data)) is [String: Any] else { throw TMDBError.failed }
        let kept: Data
        do { kept = try store(data) } catch { throw TMDBError.failed }
        responses[id] = Response(data: kept, expires: Date().addingTimeInterval(hours * 3600))
        save()
        return kept
    }

    private func save() {
        guard saving else { return }
        responses = responses.filter { $0.value.expires > Date() }
        try? FileManager.default.createDirectory(at: listFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(responses).write(to: listFile, options: .atomic)
    }

    private func cached(_ id: String, _ fetch: @escaping @Sendable (String) async throws -> TMDB.Info) async throws -> TMDB.Info {
        // Kulcs nélkül a funkció nem működik, a korábban eltárolt adatokkal sem.
        guard let key else { throw TMDBError.noKey }
        if let e = cache[id], e.expires > Date() { return e.info }
        guard !rejected else { throw TMDBError.badKey }
        if let task = running[id] { return try await task.value }
        let task = Task { try await fetch(key) }
        running[id] = task
        defer { running[id] = nil }
        let info = try await task.value
        // A hiányzó adatot hamarabb kérdezzük újra: friss filmeknél később még bekerülhet.
        let days: Double = info.poster != nil && (info.overview != nil || id.hasPrefix("q:")) ? 60 : 3
        cache[id] = Entry(info: info, expires: Date().addingTimeInterval(days * 86400))
        cache = cache.filter { $0.value.expires > Date() }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(cache).write(to: file, options: .atomic)
        return info
    }

    private func send(_ request: URLRequest) async throws -> Data {
        // Az eredeti hiba a kérés címét is tartalmazhatja, abban pedig ott lehet a kulcs.
        guard var (data, status) = try? await transport(request) else { throw TMDBError.failed }
        for _ in 0..<2 where status == 429 {
            try await Task.sleep(for: .seconds(2))
            guard let next = try? await transport(request) else { throw TMDBError.failed }
            (data, status) = next
        }
        if status == 401 { rejected = true; throw TMDBError.badKey }
        if status == 404 { throw TMDBError.missing }
        guard status == 200 else { throw TMDBError.failed }
        return data
    }
}
