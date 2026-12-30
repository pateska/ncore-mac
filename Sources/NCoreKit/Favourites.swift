import Foundation

/// A kedvencek JSON fájlban. Olvashatatlan fájlt sosem ír felül: előbb biztonsági másolatba teszi.
public struct FavouritesStore: Sendable {
    public struct Item: Codable, Equatable, Sendable {
        public var id: String
        public var title: String
        public var altTitle: String
        public var type: String
        public var cover: URL?
        public var size: String
        public var uploaded: String
        public var uploader: String
        public var seeders: Int
        public var leechers: Int
        public var imdbID: String?
        public var siteScore: Double?
    }

    /// Az 1-es változatban még csak torrentek voltak.
    private struct File: Codable {
        var version = 2
        var items: [Item]
        var films: [SavedFilm]?
    }

    public let file: URL
    /// A legutóbb felvett van elöl.
    public private(set) var torrents: [Torrent] = []
    public private(set) var films: [SavedFilm] = []
    /// A régi formátumú fájlról az első írás előtt másolat készül.
    private var migrating = false
    /// Ha igaz, a mentés le van tiltva, mert a meglévő fájl nem olvasható és nem is menthető el.
    public private(set) var blocked = false
    /// A sérült fájl másolata, ha betöltéskor készült ilyen.
    public private(set) var backup: URL?

    public init(directory: URL) {
        file = directory.appendingPathComponent("kedvencek.json")
        let data: Data
        do { data = try Data(contentsOf: file) } catch {
            blocked = FileManager.default.fileExists(atPath: file.path)
            return
        }
        if let f = try? JSONDecoder().decode(File.self, from: data), [1, 2].contains(f.version) {
            torrents = f.items.map(Torrent.init)
            films = f.films ?? []
            migrating = f.version == 1
            return
        }
        let copy = directory.appendingPathComponent("kedvencek-hibas-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(4)).json")
        do {
            try FileManager.default.moveItem(at: file, to: copy)
            backup = copy
        } catch { blocked = true }
    }

    public func contains(_ id: String) -> Bool { torrents.contains { $0.id == id } }

    public func film(_ id: String) -> SavedFilm? { films.first { $0.id == id } }

    public mutating func toggle(_ t: Torrent) throws {
        var next = torrents
        if let i = next.firstIndex(where: { $0.id == t.id }) { next.remove(at: i) } else { next.insert(t, at: 0) }
        try save(next, films)
    }

    public mutating func toggle(_ film: TMDB.Film) throws {
        var next = films
        if let i = next.firstIndex(where: { $0.id == film.id }) { next.remove(at: i) } else { next.insert(SavedFilm(film), at: 0) }
        try save(torrents, next)
    }

    /// Egy ellenőrzés eredménye. Igazat ad, ha értesíteni kell; ekkor ez a tény már el van mentve,
    /// így újraindítás után sem jön még egy értesítés.
    public mutating func record(_ id: String, _ result: FilmCheck.Result, at now: Date) throws -> Bool {
        var notify = false
        try update(id) { f in
            f.imdbID = f.imdbID ?? result.imdbID
            notify = f.record(found: result.found, at: now)
        }
        return notify
    }

    public mutating func markSeen(_ id: String, at now: Date) throws { try update(id) { $0.seen(at: now) } }
    public mutating func setIMDbID(_ imdbID: String, for id: String) throws { try update(id) { $0.imdbID = imdbID } }

    private mutating func update(_ id: String, _ change: (inout SavedFilm) -> Void) throws {
        guard let i = films.firstIndex(where: { $0.id == id }) else { return }
        var next = films
        change(&next[i])
        if next != films { try save(torrents, next) }
    }

    /// Csak sikeres mentés után változik a lista.
    private mutating func save(_ torrents: [Torrent], _ films: [SavedFilm]) throws {
        guard !blocked else { throw NCoreError.favouritesUnreadable }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if migrating {
            let copy = file.deletingLastPathComponent().appendingPathComponent("kedvencek-v1.json")
            let old = try Data(contentsOf: file)
            // Egy korábbi másolatot sem ír felül.
            if !FileManager.default.fileExists(atPath: copy.path) {
                try old.write(to: copy, options: .atomic)
            } else if try Data(contentsOf: copy) != old {
                try old.write(to: copy.deletingPathExtension().appendingPathExtension("\(UUID().uuidString.prefix(8)).json"), options: .atomic)
            }
            migrating = false
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(File(items: torrents.map(Item.init), films: films)).write(to: file, options: .atomic)
        self.torrents = torrents
        self.films = films
    }
}

extension FavouritesStore.Item {
    init(_ t: Torrent) {
        self.init(id: t.id, title: t.title, altTitle: t.altTitle, type: t.type, cover: t.coverURL, size: t.size,
                  uploaded: t.uploaded, uploader: t.uploader, seeders: t.seeders, leechers: t.leechers,
                  imdbID: t.imdbID, siteScore: t.siteScore)
    }
}

extension Torrent {
    init(_ i: FavouritesStore.Item) {
        self.init(id: i.id, title: i.title, altTitle: i.altTitle, type: i.type, coverURL: i.cover, size: i.size,
                  uploaded: i.uploaded, uploader: i.uploader, seeders: i.seeders, leechers: i.leechers)
        imdbID = i.imdbID
        siteScore = i.siteScore
        derive()
    }
}
