import Foundation

public enum TraktImportError: LocalizedError, Equatable {
    case damaged, tooLarge, nothing([String])
    public var errorDescription: String? {
        switch self {
        case .damaged: return "A fájl sérült, vagy nem a Trakt exportja."
        case .tooLarge: return "A fájl túl nagy, ezért nem olvastam be."
        case .nothing(let names):
            guard !names.isEmpty else { return "A fájlban nincs JSON, így előzmény sem." }
            return "Nem találtam benne megnézett filmet vagy részt. Ezeket a fájlokat láttam: \(names.prefix(12).joined(separator: ", "))\(names.count > 12 ? " és még \(names.count - 12)" : "")."
        }
    }
}

/// A Trakt hivatalos exportjának egyszeri beolvasása. A Trakthoz nem csatlakozik.
public struct TraktImport: Equatable, Sendable {
    public private(set) var events: [WatchEvent] = []
    /// A csomag olvashatatlan előzményfájljai.
    public private(set) var unreadable: [String] = []

    static let limits = ZipLimits(entries: 20_000, files: 5_000, size: 500 << 20)
    public static let fileLimit = 300 << 20

    public var films: Int { events.filter { $0.episode == nil }.count }
    public var episodes: Int { events.count - films }
    public var series: Int { Set(events.filter { $0.episode != nil }.map { Self.key($0.ids) }).count }
    /// A dátum nélküli vagy 1970-es bejegyzések nem számítanak bele.
    public var period: ClosedRange<Date>? {
        let d = events.compactMap(\.date).filter { $0.timeIntervalSince1970 > 86400 * 365 }
        return d.min().flatMap { a in d.max().map { a...$0 } }
    }

    public init(_ data: Data, name: String) throws {
        guard data.count <= Self.fileLimit else { throw TraktImportError.tooLarge }
        var found: [String: WatchEvent] = [:], order: [String] = [], names: [String] = [], bad: [String] = []
        func read(_ file: String, _ data: Data) {
            names.append(file)
            guard !Self.ignored(file) else { return }
            guard let items = try? JSONDecoder().decode([Lossy].self, from: data) else {
                if Self.expected(file) { bad.append(file) }
                return
            }
            for e in items.compactMap(\.value).flatMap(\.events) {
                let k = Self.key(e.ids) + "|" + (e.episode?.key ?? "film")
                if let old = found[k] {
                    found[k]!.date = [old.date, e.date].compactMap { $0 }.max()
                    found[k]!.ids.fill(from: e.ids)
                } else {
                    found[k] = e
                    order.append(k)
                }
            }
        }
        if data.starts(with: [0x50, 0x4B]) {
            do {
                try SubtitleArchive.unzip(data, limits: Self.limits) { path in
                    let last = path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? ""
                    return last.lowercased().hasSuffix(".json") && !last.hasPrefix("._") ? last : nil
                } visit: { read($0.name, $0.data) }
            } catch SubtitleFileError.tooLarge { throw TraktImportError.tooLarge } catch { throw TraktImportError.damaged }
        } else {
            guard (try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)) != nil else { throw TraktImportError.damaged }
            read(name, data)
        }
        events = order.compactMap { found[$0] }
        unreadable = bad.sorted()
        if events.isEmpty { throw bad.isEmpty ? TraktImportError.nothing(names.sorted()) : .damaged }
    }

    private static func key(_ i: MediaIDs) -> String { i.imdb ?? i.tmdb.map { "tmdb\($0)" } ?? "\(Grouping.titleKey(i.title))|\(i.year ?? 0)" }

    private static func expected(_ name: String) -> Bool { name.lowercased().range(of: "^(watched[-_])?(history|movies|shows)([-_][0-9]+)?\\.json$", options: .regularExpression) != nil }
    private static func ignored(_ name: String) -> Bool {
        name.lowercased().range(of: "^(watched[-_]playback|hidden|collection|ratings|lists?|watchlist|comments?|likes|followers|following|friends|user|notes|favorites)", options: .regularExpression) != nil
    }

    /// Egy hibás elem ne vigye magával az egész fájlt.
    private struct Lossy: Decodable {
        let value: Raw?
        init(from d: Decoder) { value = try? Raw(from: d) }
    }

    /// A három ismert alak közös leírása; a tartalom dönti el, melyik.
    private struct Raw: Decodable {
        struct IDs: Decodable { var imdb: String?; var tmdb: Int? }
        struct Media: Decodable {
            var title: String?, year: Int?, ids: IDs?
            var media: MediaIDs { MediaIDs(imdb: ids?.imdb, tmdb: ids?.tmdb, titles: [title ?? ""], year: year) }
        }
        struct Part: Decodable { var season: Int?; var number: Int? }
        struct Season: Decodable {
            struct Item: Decodable { var number: Int?; var plays: Int?; var last_watched_at: String? }
            var number: Int?, episodes: [Item]?
        }
        var watched_at: String?, last_watched_at: String?, plays: Int?
        var movie: Media?, show: Media?, episode: Part?, seasons: [Season]?
        // Ezek más jellegű listák jelei.
        var progress: Double?, collected_at: String?, rated_at: String?, hidden_at: String?, listed_at: String?

        var events: [WatchEvent] {
            guard progress == nil, collected_at == nil, rated_at == nil, hidden_at == nil, listed_at == nil else { return [] }
            if let at = watched_at ?? (movie != nil ? last_watched_at : nil) {
                if let ids = movie?.media, ids.isKnown { return [WatchEvent(ids: ids, date: JellyfinClient.date(at))] }
                if let ids = show?.media, ids.isKnown, let s = episode?.season, let n = episode?.number { return [WatchEvent(ids: ids, episode: Episode(s, n), date: JellyfinClient.date(at))] }
                return []
            }
            // Évadok nélkül egy sorozatból nem derül ki, melyik része volt meg.
            guard last_watched_at != nil, let ids = show?.media, ids.isKnown else { return [] }
            return (seasons ?? []).flatMap { s in
                (s.episodes ?? []).compactMap { e in
                    guard let n = s.number, let m = e.number, e.plays != 0 else { return nil }
                    return WatchEvent(ids: ids, episode: Episode(n, m), date: e.last_watched_at.flatMap(JellyfinClient.date))
                }
            }
        }
    }
}
