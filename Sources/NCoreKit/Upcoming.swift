import Foundation

/// Naptári nap időzóna nélkül: a TMDB éjféli UTC-időpontja így sosem csúszik át a szomszéd napra.
public struct Day: Codable, Hashable, Comparable, Sendable {
    public let year, month, day: Int

    public init(_ year: Int, _ month: Int, _ day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// A felhasználó mai napja.
    public init(_ date: Date, in zone: TimeZone = .current) {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = zone
        let p = c.dateComponents([.year, .month, .day], from: date)
        self.init(p.year!, p.month!, p.day!)
    }

    /// „2027-01-05” vagy „2027-01-05T00:00:00.000Z”; csak a dátum része számít.
    init?(_ text: String) {
        let p = text.prefix(10).split(separator: "-", omittingEmptySubsequences: false).map { Int($0) }
        guard p.count == 3, let y = p[0], let m = p[1], let d = p[2], (1...12).contains(m), (1...Self.days(y, m)).contains(d) else { return nil }
        self.init(y, m, d)
    }

    private static func days(_ year: Int, _ month: Int) -> Int {
        month == 2 ? (year % 4 == 0 && year % 100 != 0 || year % 400 == 0 ? 29 : 28) : [4, 6, 9, 11].contains(month) ? 30 : 31
    }

    /// Az `offset` hónappal későbbi hónap első és utolsó napja.
    func month(_ offset: Int) -> ClosedRange<Day> {
        let n = year * 12 + month - 1 + offset, y = n / 12, m = n % 12 + 1
        return Day(y, m, 1)...Day(y, m, Self.days(y, m))
    }

    /// Ennyi hónappal korábbi nap; rövidebb hónapban annak utolsó napja.
    func minus(months: Int) -> Day {
        let last = month(-months).upperBound
        return Day(last.year, last.month, min(day, last.day))
    }

    public static func < (a: Day, b: Day) -> Bool { (a.year, a.month, a.day) < (b.year, b.month, b.day) }

    var iso: String { String(format: "%04d-%02d-%02d", year, month, day) }
    private static let names = ["január", "február", "március", "április", "május", "június",
                                "július", "augusztus", "szeptember", "október", "november", "december"]
    public var monthTitle: String { "\(year). \(Self.names[month - 1])" }
    public var short: String { "\(Self.names[month - 1]) \(day)." }
    public var long: String { "\(year). \(short)" }
}

extension TMDB {
    /// Digitális vagy fizikai megjelenés; a mozis dátumok ide be sem kerülnek.
    public struct Release: Codable, Hashable, Sendable {
        public enum Kind: Int, Codable, Sendable { case digital = 4, physical = 5 }
        public let day: Day
        public let kind: Kind
        public let region: String
        public var isAmerican: Bool { region == "US" }

        static let regions = ["HU", "US"]

    }

    public struct Video: Codable, Equatable, Sendable {
        var iso_639_1: String?, key: String?, site: String?, type: String?, official: Bool?

        /// Csak ismert oldal és szabályos azonosító lehet belőle cím.
        var url: URL? {
            guard let key else { return nil }
            func valid(_ pattern: String) -> Bool { key.range(of: "\\A\(pattern)\\z", options: .regularExpression) != nil }
            switch site {
            case "YouTube": return valid("[A-Za-z0-9_-]{11}") ? URL(string: "https://www.youtube.com/watch?v=\(key)") : nil
            case "Vimeo": return valid("[0-9]{1,12}") ? URL(string: "https://vimeo.com/\(key)") : nil
            default: return nil
            }
        }
    }

    /// Magyar, aztán eredeti nyelvű, aztán angol; ezen belül előzetes a kedvcsináló, hivatalos a többi előtt.
    static func trailer(_ videos: [Video], original: String?) -> URL? {
        let languages = ["hu", original, "en"], types = ["Trailer", "Teaser"]
        let ranked = videos.enumerated().compactMap { i, v -> (rank: [Int], url: URL)? in
            guard let url = v.url, let language = v.iso_639_1, let l = languages.firstIndex(of: language),
                  let t = types.firstIndex(of: v.type ?? "") else { return nil }
            return ([l, t, v.official == true ? 0 : 1, i], url)
        }
        return ranked.min { $0.rank.lexicographicallyPrecedes($1.rank) }?.url
    }

    /// Egyetlen kérésből a leírás, az előzetes és a megjelenések.
    public struct Details: Codable, Equatable, Sendable {
        public var film: Film
        public var overview: String?
        var language: String?
        var trailer: URL?
        /// Jött-e nem magyar videó is; ha nem, lehet, hogy a TMDB csak magyarokat keresett.
        var otherVideos: Bool
        /// A magyar és az amerikai digitális és lemezes dátumok.
        var releases: [Release]
        /// Az első digitális, lemezes vagy tévés megjelenés bármelyik országban.
        var firstAnywhere: Day?
        /// Az eredeti bemutató.
        var premiere: Day?

        /// Csak az számít közelgőnek, aminek az első otthoni megjelenése még hátravan: régi filmekhez a TMDB
        /// később is felvesz új dátumokat, például új lemezkiadásét. A magyar dátum nyer, különben az amerikai.
        func upcoming(today: Day) -> Release? {
            for region in Release.regions {
                guard let first = releases.filter({ $0.region == region }).min(by: { ($0.day, $0.kind.rawValue) < ($1.day, $1.kind.rawValue) }),
                      first.day >= today else { continue }
                // A magyar megjelenés akkor is érdekes, ha külföldön nemrég már kijött.
                let limit = region == "HU" ? today.minus(months: 6) : today
                if let firstAnywhere, firstAnywhere < limit { continue }
                // Hiányos TMDB-adatnál a bemutató árulja el, hogy a film régi.
                if let premiere, premiere < first.day.minus(months: TMDB.longestWait) { continue }
                return first
            }
            return nil
        }
    }

    /// Ennyi hónappal a bemutató után már nem első megjelenésről van szó.
    static let longestWait = 18

    static func details(_ film: Film, key: String) -> URLRequest {
        let languages = Set(["hu", "en"] + [film.language].compactMap { $0 }).sorted().joined(separator: ",")
        return request(film.path, [("language", "hu-HU"), ("append_to_response", film.series ? "videos,translations" : "videos,translations,release_dates"),
                                   ("include_video_language", languages)], key: key)
    }

    static func videos(_ film: Film, language: String, key: String) -> URLRequest {
        request("\(film.path)/videos", [("language", language)], key: key)
    }

    static func parseVideos(_ data: Data) throws -> [Video] {
        struct Page: Decodable { var results: [Video]? }
        return try JSONDecoder().decode(Page.self, from: data).results ?? []
    }

    static func parseDetails(_ data: Data, of film: Film) throws -> Details {
        struct Raw: Decodable {
            struct Videos: Decodable { var results: [Video]? }
            struct Translations: Decodable {
                struct Item: Decodable { struct Text: Decodable { var overview: String? }; var iso_639_1: String?; var data: Text? }
                var translations: [Item]?
            }
            struct Dates: Decodable {
                struct Region: Decodable {
                    struct Item: Decodable { var release_date: String?; var type: Int? }
                    var iso_3166_1: String?
                    var release_dates: [Item]?
                }
                var results: [Region]?
            }
            var overview: String?, original_language: String?, release_date: String?
            var videos: Videos?, translations: Translations?, release_dates: Dates?
        }
        let raw = try JSONDecoder().decode(Raw.self, from: data), language = raw.original_language ?? film.language
        let videos = raw.videos?.results ?? []
        func text(_ s: String?) -> String? {
            let t = s?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return t.isEmpty ? nil : t
        }
        let translated = [language, "en"].compactMap { l in
            raw.translations?.translations?.lazy.filter { $0.iso_639_1 == l }.compactMap { text($0.data?.overview) }.first
        }.first
        let releases = (raw.release_dates?.results ?? []).filter { Release.regions.contains($0.iso_3166_1 ?? "") }.flatMap { r in
            (r.release_dates ?? []).compactMap { d -> Release? in
                guard let kind = d.type.flatMap(Release.Kind.init), let day = d.release_date.flatMap({ Day($0) }) else { return nil }
                return Release(day: day, kind: kind, region: r.iso_3166_1!)
            }
        }
        let all = (raw.release_dates?.results ?? []).flatMap { $0.release_dates ?? [] }.compactMap { d in
            d.release_date.flatMap { Day($0) }.map { (day: $0, home: [4, 5, 6].contains(d.type ?? 0)) }
        }
        // A keresés a kért régió dátumát adja vissza, a film éve viszont az elsődleges bemutatóé.
        return Details(film: try parseFilm(data, series: film.series) ?? film, overview: text(raw.overview) ?? translated, language: language,
                       trailer: trailer(videos, original: language), otherVideos: videos.contains { $0.iso_639_1 != "hu" }, releases: releases,
                       firstAnywhere: all.filter(\.home).map(\.day).min(), premiere: raw.release_date.flatMap { Day($0) } ?? all.map(\.day).min())
    }

    static func discover(_ days: ClosedRange<Day>, region: String, page: Int, key: String) -> URLRequest {
        request("/discover/movie", [("language", "hu-HU"), ("region", region), ("with_release_type", "4|5"),
                                    ("release_date.gte", days.lowerBound.iso), ("release_date.lte", days.upperBound.iso),
                                    ("primary_release_date.gte", days.lowerBound.minus(months: longestWait).iso),
                                    ("sort_by", "popularity.desc"), ("include_adult", "false"), ("page", String(page))], key: key)
    }
}

/// Egy hamarosan megjelenő film a kiválasztott dátumával.
public struct Upcoming: Identifiable, Hashable, Sendable {
    public let film: TMDB.Film
    public let release: TMDB.Release
    public var id: String { film.id }

    init?(_ details: TMDB.Details, today: Day) {
        guard let release = details.upcoming(today: today) else { return nil }
        film = details.film
        self.release = release
    }
}

/// A közelgő filmek hónaponként betöltve. A TMDB a digitális dátum szerint nem tud rendezni,
/// ezért egy „oldal” egy hónap: így a később betöltött filmek mindig a lista végére kerülnek.
public struct UpcomingList: Sendable {
    public struct Month: Identifiable, Sendable {
        public let title: String
        public var films: [Upcoming]
        /// Nem szöveg, hogy a rács a helyét mindig filmhez kösse, ne egy egész hónaphoz.
        public var id: Int { films[0].release.day.year * 12 + films[0].release.day.month }
    }

    /// Ez a hónap és a következő hat.
    static let horizon = 7
    static let limit = 200

    public let today: Day
    /// Hány hónap van betöltve.
    public private(set) var loaded = 0
    public private(set) var months: [Month] = []
    private var found: [String: Upcoming] = [:]
    public init(today: Day) { self.today = today }

    private func window(_ i: Int) -> ClosedRange<Day> {
        let m = today.month(i)
        return max(m.lowerBound, today)...m.upperBound
    }

    /// A következő betöltendő időszak; nil, ha elérte valamelyik korlátot.
    public var next: ClosedRange<Day>? {
        loaded < Self.horizon && months.reduce(0) { $0 + $1.films.count } < Self.limit ? window(loaded) : nil
    }

    /// A `next` időszak filmjei. Amelyik dátuma későbbre esik, az a saját hónapjával jelenik meg.
    public mutating func add(_ films: [Upcoming]) {
        for f in films { found[f.id] = f }
        let end = window(loaded).upperBound
        loaded += 1
        months = []
        for f in found.values.filter({ $0.release.day <= end }).sorted(by: Self.precedes) {
            let title = f.release.day.monthTitle
            if months.last?.title == title { months[months.count - 1].films.append(f) } else { months.append(Month(title: title, films: [f])) }
        }
    }

    private static func precedes(_ a: Upcoming, _ b: Upcoming) -> Bool {
        if a.release.day != b.release.day { return a.release.day < b.release.day }
        let order = a.film.title.localizedStandardCompare(b.film.title)
        return order == .orderedSame ? a.film.number < b.film.number : order == .orderedAscending
    }
}
