import Foundation

/// Egy elmentett film vagy sorozat, akkor is, ha az nCore-on még nincs fent.
public struct SavedFilm: Codable, Equatable, Identifiable, Sendable {
    public enum Status: String, Codable, Sendable { case unknown, missing, available }

    public var film: TMDB.Film
    public var imdbID: String?
    public private(set) var status = Status.unknown
    /// Az utolsó sikeres ellenőrzés ideje.
    public private(set) var checked: Date?
    /// Filmenként egyetlen értesítés jár, ezért ez sosem áll vissza.
    public private(set) var notified = false
    public var id: String { film.id }

    public init(_ film: TMDB.Film) { self.film = film }

    /// Egy sikeres ellenőrzés eredménye. Igazat ad, ha most jelent meg, és értesíteni kell róla.
    /// Ami a mentéskor már fent volt, arról nem szól.
    mutating func record(found: Bool, at now: Date) -> Bool {
        checked = now
        guard found else {
            if status == .unknown { status = .missing }
            return false
        }
        defer { status = .available }
        guard status == .missing, !notified else { return false }
        notified = true
        return true
    }

    /// A felhasználó maga nyitotta meg, és látta a találatot; erről már nem kell értesíteni.
    mutating func seen(at now: Date) {
        checked = now
        status = .available
        notified = true
    }
}

/// Mikor melyik mentett filmet kell ellenőrizni. Az időt mindig kívülről kapja.
public struct FilmWatcher: Sendable {
    static let interval: TimeInterval = 6 * 3600
    private var failures = 0
    private var blockedUntil = Date.distantPast
    private var postponed: [String: Date] = [:]
    public init() {}

    /// A legrégebben esedékes film. Mentés után az első állapotot kikapcsolt figyelésnél is megállapítja.
    public func due(_ films: [SavedFilm], watching: Bool, now: Date) -> SavedFilm? {
        guard now >= blockedUntil else { return nil }
        return candidates(films, watching, now).filter { $0.date <= now }.min { $0.date < $1.date }?.film
    }

    /// Mikor lesz legközelebb teendő; nil, ha nincs mit figyelni.
    public func next(_ films: [SavedFilm], watching: Bool, now: Date) -> Date? {
        candidates(films, watching, now).map(\.date).min().map { max($0, blockedUntil) }
    }

    private func candidates(_ films: [SavedFilm], _ watching: Bool, _ now: Date) -> [(film: SavedFilm, date: Date)] {
        films.filter { $0.status == .unknown || $0.status == .missing && watching }.map { f in
            // Visszaállított óránál a jövőbeli időpont ne tiltsa le az ellenőrzést.
            let regular = f.checked.map { $0 > now ? now : $0.addingTimeInterval(Self.interval) } ?? .distantPast
            return (f, max(regular, postponed[f.id] ?? .distantPast))
        }
    }

    public mutating func succeeded() { failures = 0 }

    /// Hiba után minden film vár: 5 perc, majd mindig a duplája, legfeljebb 6 óra.
    public mutating func failed(now: Date) {
        failures = min(failures + 1, 10)
        blockedUntil = now.addingTimeInterval(min(300 * pow(2, Double(failures - 1)), Self.interval))
    }

    /// Csak ezt az egy filmet halasztja, ha most nem dönthető el az állapota.
    public mutating func postpone(_ id: String, now: Date) { postponed[id] = now.addingTimeInterval(1800) }

    /// Bejelentkezés vagy új TMDB-kulcs után nem kell kivárni a korábbi hibák miatti szünetet.
    public mutating func reset() { self = FilmWatcher() }
}

public enum FilmCheck {
    public struct Result: Equatable, Sendable {
        public var found: Bool
        public var imdbID: String?
    }

    /// Megnézi, fent van-e a film. nil, ha nem dönthető el; hibánál dob, és ilyenkor semmit sem szabad feljegyezni.
    public static func run(_ saved: SavedFilm, settings: CategorySettings,
                           imdbID: (TMDB.Film) async throws -> String?,
                           search: (Query) async throws -> [Torrent],
                           pause: () async throws -> Void) async throws -> Result? {
        var id = saved.imdbID, idFailed = false
        if id == nil {
            do { id = try await imdbID(saved.film) } catch { idFailed = true }
        }
        let searches = ReleaseSearch.searches(for: saved.film, imdbID: id).map { $0.limited(to: settings) }
        guard let first = searches.first, !first.query.types.isEmpty else { return nil }
        for (i, s) in searches.enumerated() {
            if i > 0 { try await pause() }
            if try await search(s.query).contains(where: s.confirms) { return Result(found: true, imdbID: id) }
        }
        // Azonosító nélkül egy régóta fent lévő film is hiányzónak tűnhetne, és később hamis értesítést adna.
        return idFailed ? nil : Result(found: false, imdbID: id)
    }
}
