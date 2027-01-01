import Foundation

/// Egy film vagy sorozat azonosítói. Cím és év szerint csak akkor egyezik, ha azonosító nem dönti el.
public struct MediaIDs: Codable, Equatable, Sendable {
    public var imdb: String?
    public var tmdb: Int?
    /// A kiírható cím elöl, utána a többi ismert.
    public var titles: [String]
    public var year: Int?
    public var title: String { titles.first ?? "" }

    public init(imdb: String? = nil, tmdb: Int? = nil, titles: [String] = [], year: Int? = nil) {
        self.imdb = imdb.flatMap { $0.range(of: "\\Att[0-9]{5,12}\\z", options: .regularExpression) == nil ? nil : $0 }
        self.tmdb = tmdb.flatMap { $0 > 0 ? $0 : nil }
        self.titles = titles.filter { !$0.isEmpty }
        self.year = year
    }

    public init(_ t: Torrent, imdbID: String?) {
        self.init(imdb: imdbID ?? t.imdbID, titles: [t.readableTitle, t.otherTitle ?? "", ReleaseInfo.headline(title: t.title, altTitle: "").title], year: t.anyYear)
    }

    public init(_ f: TMDB.Film, imdbID: String? = nil) { self.init(imdb: imdbID, tmdb: f.number, titles: [f.title, f.originalTitle], year: f.year) }

    /// Azonosító vagy cím és év nélkül később semmivel nem lehetne összepárosítani.
    public var isKnown: Bool { hasID || (year != nil && !keys.isEmpty) }
    /// Sorozatnál a cím is elég, hogy egy hiányos adatú se tűnjön el.
    var isKnownSeries: Bool { hasID || !keys.isEmpty }
    public var hasID: Bool { imdb != nil || tmdb != nil }
    var keys: Set<String> {
        // Év nélküli cím csak egy másik év nélkülivel egyezhet.
        Set(titles.map(Grouping.titleKey).filter { !$0.isEmpty }.map { "\($0)|\(year.map(String.init) ?? "?")" })
    }
    func conflicts(with o: MediaIDs) -> Bool { (imdb != nil && o.imdb != nil && imdb != o.imdb) || (tmdb != nil && o.tmdb != nil && tmdb != o.tmdb) }

    mutating func fill(from o: MediaIDs) {
        imdb = imdb ?? o.imdb
        tmdb = tmdb ?? o.tmdb
        year = year ?? o.year
        titles += o.titles.filter { !titles.contains($0) }.prefix(max(0, 4 - titles.count))
    }
}

/// Miből tudni, hogy egy film vagy rész már megvolt.
public struct WatchMark: Codable, Equatable, Sendable {
    public enum Source: String, Codable, Sendable, CaseIterable { case jellyfin, trakt, manual }
    /// Az utolsó lejátszás ideje forrásonként; ha nem tudni, nagyon régi dátum.
    public private(set) var dates: [String: Date] = [:]
    /// A Jellyfin elemei, amikből a jelölés jött; ugyanaz a film többször is meglehet.
    public internal(set) var items: Set<String> = []
    /// A felhasználó szerint ekkor még nem látta; csak egy ennél újabb lejátszás írja felül.
    public internal(set) var unseen: Date?

    public static let unknownDate = Date(timeIntervalSince1970: 0)
    public var sources: Set<Source> { Set(dates.keys.compactMap(Source.init)) }
    public var latest: Date? { dates.values.max() }
    public var isSeen: Bool { latest.map { $0 > unseen ?? .distantPast } ?? false }
    var isEmpty: Bool { dates.isEmpty && unseen == nil }

    subscript(_ s: Source) -> Date? {
        get { dates[s.rawValue] }
        set { dates[s.rawValue] = newValue }
    }

    mutating func add(_ s: Source, _ date: Date?) { self[s] = max(self[s] ?? Self.unknownDate, date ?? Self.unknownDate) }

    mutating func merge(_ o: WatchMark) {
        for (k, d) in o.dates { dates[k] = max(dates[k] ?? d, d) }
        items.formUnion(o.items)
        unseen = [unseen, o.unseen].compactMap { $0 }.max()
    }

    mutating func markManually(_ now: Date) {
        unseen = nil
        self[.manual] = now
    }

    /// A saját jelölést törli; ha más forrás is van, helyi „nem láttam” jelölés kerül fölé.
    mutating func undo(_ now: Date) {
        self[.manual] = nil
        unseen = latest.map { max($0, now) }
    }
}

public struct Episode: Hashable, Comparable, Codable, Sendable {
    public var season: Int, number: Int
    public init(_ season: Int, _ number: Int) { (self.season, self.number) = (season, number) }
    public static func < (a: Episode, b: Episode) -> Bool { (a.season, a.number) < (b.season, b.number) }
    public var code: String { String(format: "S%02dE%02d", season, number) }
    public var text: String { "\(season). évad \(number). rész" }
    /// A fájlban és a térképekben ez a kulcs.
    var key: String { "\(season)x\(number)" }
    init?(key: String) {
        let p = key.split(separator: "x").compactMap { Int($0) }
        guard p.count == 2 else { return nil }
        self.init(p[0], p[1])
    }
}

public protocol WatchedEntry: Codable, Equatable, Sendable {
    var ids: MediaIDs { get set }
    init(ids: MediaIDs)
    static func accepts(_ ids: MediaIDs) -> Bool
    mutating func merge(_ other: Self)
}

public struct WatchedFilm: WatchedEntry {
    public var ids: MediaIDs
    public internal(set) var mark = WatchMark()
    public init(ids: MediaIDs) { self.ids = ids }
    public mutating func merge(_ o: WatchedFilm) {
        ids.fill(from: o.ids)
        mark.merge(o.mark)
    }
    public static func accepts(_ ids: MediaIDs) -> Bool { ids.isKnown }
}

public struct WatchedSeries: WatchedEntry {
    public var ids: MediaIDs
    /// Kulcs: „évadxrész”.
    var episodes: [String: WatchMark] = [:]
    /// Nem kell a Folytatásban.
    public var hidden = false
    public init(ids: MediaIDs) { self.ids = ids }

    public static func accepts(_ ids: MediaIDs) -> Bool { ids.isKnownSeries }

    public subscript(_ e: Episode) -> WatchMark? {
        get { episodes[e.key] }
        set { episodes[e.key] = newValue?.isEmpty == true ? nil : newValue }
    }
    public var seen: [Episode] { episodes.filter(\.value.isSeen).compactMap { Episode(key: $0.key) } }
    /// A legkésőbbi megnézett rész; a különkiadások (0. évad) nem számítanak.
    public var highest: Episode? { seen.filter { $0.season > 0 }.max() }
    public var latest: Date { episodes.values.filter(\.isSeen).compactMap(\.latest).max() ?? WatchMark.unknownDate }
    /// A Jellyfinben látott utolsó lejátszás legalább olyan friss-e, mint a többi forrásé.
    public var jellyfinIsNewest: Bool { episodes.values.compactMap { $0[.jellyfin] }.max().map { $0 >= latest } ?? false }

    public mutating func merge(_ o: WatchedSeries) {
        ids.fill(from: o.ids)
        for (k, m) in o.episodes { episodes[k] = episodes[k].map { var n = $0; n.merge(m); return n } ?? m }
        hidden = hidden || o.hidden
    }
}

/// Bejegyzések gyors kereséssel: IMDb-, majd TMDB-azonosító, végül cím és év, ha pontosan egy illik rá.
public struct WatchedTable<Entry: WatchedEntry>: Equatable, Sendable {
    public private(set) var entries: [Entry] = []
    private var imdb: [String: Int] = [:], tmdb: [Int: Int] = [:], titles: [String: Set<Int>] = [:]

    init(_ entries: [Entry] = []) { entries.forEach { update($0.ids) { [e = $0] in $0.merge(e) } } }
    public static func == (a: Self, b: Self) -> Bool { a.entries == b.entries }

    public func find(_ ids: MediaIDs) -> Entry? { index(ids).map { entries[$0] } }

    /// Ha csak a cím ismert: pontosan egy ilyen című bejegyzés.
    public func find(title: String) -> Entry? {
        let key = Grouping.titleKey(title), hits = entries.filter { $0.ids.titles.contains { Grouping.titleKey($0) == key } }
        return key.isEmpty || hits.count != 1 ? nil : hits[0]
    }

    private func index(_ ids: MediaIDs) -> Int? {
        if let i = ids.imdb.flatMap({ imdb[$0] }) ?? ids.tmdb.flatMap({ tmdb[$0] }) { return i }
        let hits = ids.keys.reduce(into: Set<Int>()) { $0.formUnion(titles[$1] ?? []) }
        // Több azonos című film közül nem találgat, eltérő azonosítójút pedig nem fogad el.
        guard hits.count == 1, let i = hits.first, !entries[i].ids.conflicts(with: ids) else { return nil }
        return i
    }

    /// Megkeresi vagy felveszi. Ha az azonosítók két meglévőt kötnek össze, azok egyesülnek.
    mutating func update(_ ids: MediaIDs, _ change: (inout Entry) -> Void) {
        guard Entry.accepts(ids) else { return }
        if let a = ids.imdb.flatMap({ imdb[$0] }), let b = ids.tmdb.flatMap({ tmdb[$0] }), a != b, !entries[a].ids.conflicts(with: entries[b].ids) {
            entries[a].merge(entries[b])
            entries.remove(at: b)
            reindex()
        }
        let i: Int
        // Több azonos című között az azonosító nélküli a saját korábbi bejegyzését kapja, nem újat.
        if let found = index(ids) ?? (ids.hasID ? nil : ids.keys.flatMap { titles[$0] ?? [] }.first { !entries[$0].ids.hasID }) { i = found } else {
            i = entries.count
            entries.append(Entry(ids: ids))
        }
        // Ellentmondó azonosítóval nem írja felül a meglévőt.
        entries[i].ids.fill(from: ids)
        change(&entries[i])
        register(i)
    }

    mutating func change(where keep: (Entry) -> Bool = { _ in true }, _ change: (inout Entry) -> Void) {
        for i in entries.indices { change(&entries[i]) }
        entries.removeAll { !keep($0) }
        reindex()
    }

    private mutating func register(_ i: Int) {
        let ids = entries[i].ids
        if let id = ids.imdb { imdb[id] = i }
        if let id = ids.tmdb { tmdb[id] = i }
        for k in ids.keys { titles[k, default: []].insert(i) }
    }

    private mutating func reindex() {
        (imdb, tmdb, titles) = ([:], [:], [:])
        entries.indices.forEach { register($0) }
    }
}

/// Egy forrásból érkező megnézett film vagy rész.
public struct WatchEvent: Equatable, Sendable {
    public var ids: MediaIDs
    /// nil, ha film.
    public var episode: Episode?
    public var date: Date?
    /// A Jellyfin elemének azonosítója.
    public var item: String?
    public init(ids: MediaIDs, episode: Episode? = nil, date: Date?, item: String? = nil) {
        (self.ids, self.episode, self.date, self.item) = (ids, episode, date, item)
    }
}

/// A megnézett filmek és részek egy JSON fájlban. Olvashatatlan fájlt sosem ír felül: előbb félreteszi.
public struct WatchedStore: Equatable, Sendable {
    private struct File: Codable { var version = 1; var films: [WatchedFilm]; var series: [WatchedSeries] }

    public let file: URL
    public private(set) var films = WatchedTable<WatchedFilm>()
    public private(set) var series = WatchedTable<WatchedSeries>()
    public private(set) var blocked = false
    public private(set) var backup: URL?

    public init(directory: URL) {
        file = directory.appendingPathComponent("megnezett.json")
        let data: Data
        do { data = try Data(contentsOf: file) } catch {
            blocked = FileManager.default.fileExists(atPath: file.path)
            return
        }
        if let f = try? JSONDecoder().decode(File.self, from: data), f.version == 1 {
            films = WatchedTable(f.films)
            series = WatchedTable(f.series)
            return
        }
        let copy = directory.appendingPathComponent("megnezett-hibas-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(4)).json")
        do {
            try FileManager.default.moveItem(at: file, to: copy)
            backup = copy
        } catch { blocked = true }
    }

    public var isEmpty: Bool { films.entries.isEmpty && series.entries.isEmpty }

    // MARK: Lekérdezés

    public func mark(_ ids: MediaIDs, _ e: Episode?) -> WatchMark? {
        if let e { series.find(ids)?[e] } else { films.find(ids)?.mark }
    }
    public func isSeen(_ ids: MediaIDs, _ e: Episode?) -> Bool { mark(ids, e)?.isSeen == true }

    public func count(_ s: WatchMark.Source) -> (films: Int, episodes: Int) {
        (films.entries.filter { $0.mark[s] != nil }.count, series.entries.reduce(0) { $0 + $1.episodes.values.filter { $0[s] != nil }.count })
    }

    // MARK: Módosítás; csak sikeres mentés után változik bármi

    public mutating func add(_ events: [WatchEvent], from source: WatchMark.Source) throws {
        try commit { s in
            for e in events {
                func apply(_ m: inout WatchMark) {
                    m.add(source, e.date)
                    if let i = e.item { m.items.insert(i) }
                }
                if let n = e.episode {
                    s.series.update(e.ids) { var m = $0[n] ?? WatchMark(); apply(&m); $0[n] = m }
                } else { s.films.update(e.ids) { apply(&$0.mark) } }
            }
        }
    }

    public mutating func setSeen(_ seen: Bool, _ ids: MediaIDs, _ episodes: [Episode], now: Date) throws {
        func apply(_ m: inout WatchMark) { if seen { m.markManually(now) } else { m.undo(now) } }
        try commit { s in
            if episodes.isEmpty { s.films.update(ids) { apply(&$0.mark) } } else {
                s.series.update(ids) { for e in episodes { var m = $0[e] ?? WatchMark(); apply(&m); $0[e] = m } }
            }
        }
    }

    public mutating func hide(_ hidden: Bool, _ ids: MediaIDs) throws { try commit { $0.series.update(ids) { $0.hidden = hidden } } }

    /// Mindent töröl, ami egy forrásból jött; amit más is igazol, az megmarad.
    public mutating func remove(_ source: WatchMark.Source) throws {
        func strip(_ m: inout WatchMark) {
            m[source] = nil
            if source == .jellyfin { m.items = [] }
            if m.dates.isEmpty { m.unseen = nil }
        }
        try change(strip)
    }

    /// A Jellyfin-elemek, amikből korábban jelölés jött, de most nincsenek a megnézettek között.
    public func missingItems(from events: [WatchEvent]) -> [String] {
        let now = Set(events.compactMap(\.item))
        let marks = films.entries.map(\.mark) + series.entries.flatMap { $0.episodes.values }
        return marks.filter { $0[.jellyfin] != nil && $0.items.isDisjoint(with: now) }.flatMap(\.items).sorted()
    }

    /// `unplayed`: a könyvtárban most is meglévő, de már nem megnézett elemek. A hiányzókról ebből semmi nem következik.
    public mutating func drop(unplayed: Set<String>, played: Set<String>) throws {
        guard !unplayed.isEmpty else { return }
        try change { m in
            guard m[.jellyfin] != nil, !m.items.isDisjoint(with: unplayed), m.items.isDisjoint(with: played) else { return }
            m.items.subtract(unplayed)
            m[.jellyfin] = nil
            if m.dates.isEmpty { m.unseen = nil }
        }
    }

    private mutating func change(_ f: (inout WatchMark) -> Void) throws {
        try commit { s in
            s.films.change(where: { !$0.mark.isEmpty }) { f(&$0.mark) }
            s.series.change(where: { !$0.episodes.isEmpty || $0.hidden }) { e in
                for k in e.episodes.keys {
                    f(&e.episodes[k]!)
                    if e.episodes[k]!.isEmpty { e.episodes[k] = nil }
                }
            }
        }
    }

    private mutating func commit(_ body: (inout WatchedStore) -> Void) throws {
        guard !blocked else { throw WatchedError.unreadable }
        var next = self
        body(&next)
        guard next != self else { return }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        // Az üresre visszavont bejegyzések nem kerülnek a fájlba.
        try encoder.encode(File(films: next.films.entries.filter { !$0.mark.isEmpty }, series: next.series.entries.filter { !$0.episodes.isEmpty || $0.hidden })).write(to: file, options: .atomic)
        self = next
    }
}

public enum WatchedError: LocalizedError {
    case unreadable
    public var errorDescription: String? { "A megnézettek fájlja nem olvasható, ezért nem mentek bele." }
}

/// Egy torrent által tartalmazott részek.
public enum WatchTarget: Equatable, Sendable {
    case film
    case episodes([Episode])
    /// Teljes évad vagy évadok.
    case seasons(ClosedRange<Int>)

    /// nil, ha nem film vagy sorozat, vagy a sorozat része nem derül ki a névből.
    public init?(_ t: Torrent) {
        guard t.isVideo else { return nil }
        guard t.isSeries else { self = .film; return }
        guard let s = t.seasons else { return nil }
        if s.count == 1, let e = ReleaseInfo.episodes(in: t.title) {
            guard e.count <= 60 else { return nil }
            self = .episodes(e.map { Episode(s.lowerBound, $0) })
        } else { self = .seasons(s) }
    }
}

/// A következő megnézendő rész kiszámítása a TMDB adataiból.
public enum NextEpisode: Equatable, Sendable {
    /// Már leadták.
    case ready(TMDB.EpisodeInfo)
    /// Mindent látott, de a következő rész dátuma ismert.
    case coming(TMDB.EpisodeInfo)
    /// Mindent látott, a folytatás dátuma még nem ismert.
    case waiting
    /// Mindent látott, és a sorozat véget ért.
    case finished
    /// Van újabb rész, de a TMDB-ről hiányzik az adata.
    case unknown

    public static func find(after last: Episode, in info: TMDB.SeriesInfo, today: Day, load: (Int) async throws -> [TMDB.EpisodeInfo]) async throws -> NextEpisode {
        let coming = info.coming.flatMap { Episode($0.season, $0.number) > last ? $0 : nil }
        // A tárolt válasz óta a bejelentett rész is megjelenhetett.
        let isOut = coming?.aired.map { $0 <= today } ?? false
        let isBehind = info.lastAired.map { $0 > last } ?? true
        // A megjelenés napján a TMDB összegzése késhet, ezért kimaradt résznél az évad dátumai döntenek.
        let skips = coming.map { Episode($0.season, $0.number) != Episode(last.season, last.number + 1) } ?? false
        if isOut || isBehind || skips {
            for s in info.seasons where s >= last.season {
                let aired: [TMDB.EpisodeInfo]
                do { aired = try await load(s).filter { ($0.aired.map { $0 <= today } ?? false) && Episode(s, $0.number) > last } } catch TMDBError.missing { continue }
                if let next = aired.min(by: { $0.number < $1.number }) { return .ready(next) }
            }
            if isOut, let coming { return .ready(coming) }
            if isBehind, info.lastAired != nil { return .unknown }
        }
        if let coming, coming.aired != nil { return .coming(coming) }
        return info.ended ? .finished : .waiting
    }
}
