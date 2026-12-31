import Foundation

public enum SubDLError: LocalizedError, Equatable {
    case noKey, badKey, offline, failed, quota, missing
    case notEntitled, translationQuota, needsEpisode, rejected(String)

    public var errorDescription: String? {
        switch self {
        case .noKey: "A feliratokhoz SubDL-kulcs kell."
        case .badKey: "A SubDL nem fogadta el a kulcsot."
        case .offline: "Nincs internetkapcsolat."
        case .failed: "A SubDL most nem érhető el, vagy váratlan választ adott."
        case .quota: "Elfogyott a SubDL-kulcs napi kerete, vagy túl sok volt a kérés. Próbáld később."
        case .missing: "Ez a felirat már nincs meg a SubDL-en."
        case .notEntitled: "A SubDL-csomagodban nincs gépi fordítás. Ehhez Plus vagy Pro csomag kell."
        case .translationQuota: "Elfogyott a havi fordítási keret."
        case .needsEpisode: "Ebben a csomagban több felirat van, ezért nem fordítható le egyben."
        case .rejected(let text): "A SubDL ezt válaszolta: \(text)"
        }
    }
}

/// Egy letölthető felirat: egyetlen fájl, vagy több fájlt tartalmazó csomag.
public struct Subtitle: Identifiable, Hashable, Sendable {
    public enum Language: String, Codable, CaseIterable, Sendable {
        case hungarian = "hu", english = "en", german = "de", french = "fr", spanish = "es", italian = "it", polish = "pl", romanian = "ro", slovak = "sk", croatian = "hr"
        /// A torrentek részletei ezeket keresik.
        public static let standard: [Language] = [.hungarian, .english]
        public var label: String {
            switch self {
            case .hungarian: "Magyar"
            case .english: "Angol"
            case .german: "Német"
            case .french: "Francia"
            case .spanish: "Spanyol"
            case .italian: "Olasz"
            case .polish: "Lengyel"
            case .romanian: "Román"
            case .slovak: "Szlovák"
            case .croatian: "Horvát"
            }
        }
        /// A kétnyelvű felirat is magyar.
        var codes: String { self == .hungarian ? "HU,HU_EN" : rawValue.uppercased() }
        init?(_ raw: String) {
            switch raw.lowercased() {
            case "hu", "hun", "hungarian", "hu_en", "hungarian/english", "hungarian_english": self = .hungarian
            case "en", "eng", "english": self = .english
            case "de", "ger", "deu", "german": self = .german
            case "fr", "fre", "fra", "french": self = .french
            case "es", "spa", "spanish": self = .spanish
            case "it", "ita", "italian": self = .italian
            case "pl", "pol", "polish": self = .polish
            case "ro", "rum", "ron", "romanian": self = .romanian
            case "sk", "slo", "slk", "slovak": self = .slovak
            case "hr", "hrv", "croatian": self = .croatian
            default: return nil
            }
        }
    }

    public var nID: String?
    /// Csomagból kiválasztott egyetlen fájl azonosítója.
    public var fileID: String?
    public var name: String
    /// Azok a kiadások, amelyekhez a feltöltő szerint jó.
    var releases: [String] = []
    public var language: Language
    public var hearingImpaired = false
    public var fullSeason = false
    /// Hány fájl van benne; nil, ha a SubDL nem írta meg.
    public var files: Int?
    var season: Int?
    var episodes: ClosedRange<Int>?
    var url: URL?
    /// Az egyetlen fájl neve.
    public var fileName: String?
    public var score = 0
    public var isGood: Bool { score >= SubtitleMatch.good }
    public var id: String { [nID ?? url?.path ?? name, fileID].compactMap { $0 }.joined(separator: "/") }
    /// A fordításhoz egyetlen felirat kell.
    public var isTranslatable: Bool { language == .english && nID != nil && (fileID != nil || !(fullSeason || (files ?? 1) > 1)) }
}

/// Mit keressen egy torrenthez.
public struct SubtitleQuery: Equatable, Sendable {
    /// A SubDL-nek küldött azonosító: IMDb-azonosító, ennek hiányában a SubDL sajátja.
    let title: (name: String, value: String)
    /// A torrent neve; üres, ha torrent nélkül keres, ilyenkor nincs mihez hasonlítani.
    public let release: String
    public let languages: [Subtitle.Language]
    let series: Bool
    let seasons: ClosedRange<Int>?
    let episodes: ClosedRange<Int>?

    /// Csak filmhez és sorozathoz, IMDb-azonosítóval.
    public init?(_ t: Torrent, imdbID: String?) {
        guard t.isVideo, let imdbID, imdbID.range(of: "\\Att[0-9]+\\z", options: .regularExpression) != nil else { return nil }
        title = ("imdb_id", imdbID)
        languages = Subtitle.Language.standard
        release = t.title
        series = t.isSeries
        seasons = series ? ReleaseInfo.seasons(in: t.title) : nil
        episodes = series ? ReleaseInfo.episodes(in: t.title) : nil
    }

    /// Torrent nélkül, egy kiválasztott címhez.
    public init(_ t: SubtitleTitle, season: Int?, episode: Int?, languages: [Subtitle.Language]) {
        title = t.imdbID.map { ("imdb_id", $0) } ?? ("sd_id", t.id)
        release = ""
        self.languages = languages
        series = t.series
        seasons = t.series ? season.map { $0...$0 } : nil
        episodes = t.series && season != nil ? episode.map { $0...$0 } : nil
    }

    public static func == (a: SubtitleQuery, b: SubtitleQuery) -> Bool {
        a.title == b.title && a.release == b.release && a.languages == b.languages && a.series == b.series && a.seasons == b.seasons && a.episodes == b.episodes
    }

    /// Nyelvenként ezeket próbálja sorban, amíg nincs találat.
    var attempts: [[(String, String)]] {
        guard series, let seasons else { return [[]] }
        let season = seasons.count == 1 ? [("season", String(seasons.lowerBound))] : []
        let packs = season + [("full_season", "1")]
        if let e = episodes { return [season + [("episode", String(e.lowerBound))], packs] }
        // Torrent nélkül az évad minden felirata érdekes, nem csak a csomagok.
        if release.isEmpty { return [season, packs] }
        return season.isEmpty ? [packs] : [packs, season]
    }

    /// Egy rész keresésekor az évadcsomagból csak az a rész kell.
    func pick(_ s: Subtitle, files: [Subtitle]) -> Subtitle? {
        if let seasons, let own = s.season, own > 0, !seasons.contains(own) { return nil }
        guard let episodes else {
            // Egyetlen fájlnál nem kell a teljes csomag.
            return files.count == 1 && !s.fullSeason ? files[0] : s
        }
        let hits = files.filter { $0.episodes.map(episodes.overlaps) == true && ($0.season == nil || seasons?.contains($0.season!) == true) }
        if hits.count == 1 { return hits[0] }
        if let own = s.episodes, !own.overlaps(episodes) { return nil }
        // Évadcsomag, amiben a SubDL szerint nincs ilyen rész.
        if s.fullSeason, !files.isEmpty { return nil }
        return files.count == 1 && !s.fullSeason ? files[0] : s
    }
}

/// Egy film vagy sorozat a SubDL címkeresőjéből.
public struct SubtitleTitle: Identifiable, Hashable, Sendable {
    public let id: String
    public var imdbID: String?
    public var name: String
    public var originalName: String?
    public var year: Int?
    public var series: Bool
    public var count: Int?
}

/// A fordítási jogosultság és keret; nil, amit a válaszból nem lehet biztosan kiolvasni.
public struct TranslationQuota: Equatable, Sendable {
    public var eligible: Bool?
    public var remaining: Int?
    public var limit: Int?
    public init(eligible: Bool? = nil, remaining: Int? = nil, limit: Int? = nil) {
        (self.eligible, self.remaining, self.limit) = (eligible, remaining, limit)
    }
}

public struct TranslationJob: Equatable, Sendable {
    public enum Phase: Equatable, Sendable { case running, ready, failed }
    public var id: String
    public var phase: Phase
    /// Százalék, ha a SubDL megírja.
    public var progress: Int?
}

public enum SubDL {
    static let api = URL(string: "https://api.subdl.com/api/v2")!
    static let files = URL(string: "https://dl.subdl.com")!
    public static let keyPage = URL(string: "https://subdl.com/panel/api")!

    /// A kulcs csak a SubDL kiszolgálóira mehet, és csak titkosítva.
    public static func isOwn(_ url: URL?) -> Bool {
        guard let url, url.scheme == "https", let host = url.host?.lowercased() else { return false }
        return host == "subdl.com" || host.hasSuffix(".subdl.com")
    }

    /// Átirányításkor a rendszer a saját fejléceket máshová is továbbvinné; idegen címre a kulcs nem mehet.
    public static func redirected(_ r: URLRequest) -> URLRequest? {
        guard r.url?.scheme == "https" else { return nil }
        guard !isOwn(r.url) else { return r }
        var r = r
        for h in ["Authorization", "X-API-Key"] { r.setValue(nil, forHTTPHeaderField: h) }
        return r
    }

    /// A kulcs mindig fejlécben megy, így egyetlen címben sincs benne.
    static func request(_ url: URL, key: String, body: [String: String]? = nil) -> URLRequest {
        var r = URLRequest(url: url, timeoutInterval: 30)
        r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        r.setValue(key, forHTTPHeaderField: "X-API-Key")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            r.httpMethod = "POST"
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try? JSONSerialization.data(withJSONObject: body, options: .sortedKeys)
        }
        return r
    }

    static func search(_ q: SubtitleQuery, _ language: Subtitle.Language, _ extra: [(String, String)], key: String) -> URLRequest {
        var c = URLComponents(url: api.appendingPathComponent("subtitles/search"), resolvingAgainstBaseURL: false)!
        c.queryItems = ([q.title, ("type", q.series ? "tv" : "movie"), ("languages", language.codes),
                         ("subs_per_page", "30"), ("releases", "1"), ("unpack", "1")] + extra).map { URLQueryItem(name: $0.0, value: $0.1) }
        return request(c.url!, key: key)
    }

    static func titles(_ text: String, series: Bool?, key: String) -> URLRequest {
        var c = URLComponents(url: api.appendingPathComponent("movies/search"), resolvingAgainstBaseURL: false)!
        c.queryItems = ([("q", text), ("limit", "30")] + (series.map { [("type", $0 ? "tv" : "movie")] } ?? [])).map { URLQueryItem(name: $0.0, value: $0.1) }
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return request(c.url!, key: key)
    }

    static func download(_ s: Subtitle, key: String) -> URLRequest? {
        if let url = s.url { return request(url, key: key) }
        guard let n = s.nID else { return nil }
        return request(api.appendingPathComponent("subtitles/\(n)/download"), key: key)
    }

    static func translation(_ id: String, _ part: String? = nil, key: String) -> URLRequest {
        request(api.appendingPathComponent("ai/translations/\(id)" + (part.map { "/\($0)" } ?? "")), key: key)
    }

    // MARK: Válaszok

    typealias JSON = [String: Any]

    static func object(_ data: Data) -> JSON? { (try? JSONSerialization.jsonObject(with: data)) as? JSON }
    private static func text(_ v: Any?) -> String? {
        if let s = v as? String { let t = s.trimmingCharacters(in: .whitespacesAndNewlines); return t.isEmpty ? nil : t }
        // Az azonosító szám is lehet, a logikai érték viszont nem az.
        guard let n = v as? NSNumber, !isBool(n) else { return nil }
        return n.stringValue
    }
    private static func isBool(_ n: NSNumber) -> Bool { CFGetTypeID(n) == CFBooleanGetTypeID() }
    private static func number(_ v: Any?) -> Int? {
        if let n = v as? NSNumber, !isBool(n), n.doubleValue.isFinite, abs(n.doubleValue) < 1e9 { return n.intValue }
        return (v as? String).flatMap { Int($0) }
    }
    private static func flag(_ v: Any?) -> Bool? {
        if let n = v as? NSNumber { return n.boolValue }
        switch (v as? String)?.lowercased() { case "1", "true": return true; case "0", "false": return false; default: return nil }
    }
    /// Az azonosító a kérés útvonalába kerül, ezért csak egyszerű jelek lehetnek benne.
    static func identifier(_ v: Any?) -> String? {
        text(v).flatMap { $0.range(of: "\\A[A-Za-z0-9_-]{1,128}\\z", options: .regularExpression) == nil ? nil : $0 }
    }
    private static func link(_ v: Any?) -> URL? {
        guard let s = text(v), let u = URL(string: s, relativeTo: files)?.absoluteURL, isOwn(u) else { return nil }
        // A feliratok letöltési címe; más (például a weboldal lapja) nem fájl.
        return u.host == files.host && u.path.hasPrefix("/subtitle/") && u.query == nil ? u : nil
    }
    private static func range(_ row: JSON) -> ClosedRange<Int>? {
        let a = number(row["episode_from"]) ?? number(row["episode"]), b = number(row["episode_end"]) ?? a
        guard let a, let b, a > 0, b >= a else { return number(row["episode"]).flatMap { $0 > 0 ? $0...$0 : nil } }
        return a...b
    }

    /// Hibás állapotkódhoz tartozó hiba. A `error` lehet szöveg és objektum is.
    static func failure(_ status: Int, _ data: Data) -> SubDLError {
        let root = object(data), inner = root?["error"] as? JSON
        let code = (text(inner?["code"]) ?? text(root?["code"]) ?? text(root?["error"]) ?? "").lowercased()
        if code.contains("translation_quota") { return .translationQuota }
        if code.contains("not_entitled") || code.contains("pro_required") || status == 402 { return .notEntitled }
        // A védelmi réteg is adhat 403-at, az viszont nem JSON.
        if status == 401 || (status == 403 && root != nil) { return .badKey }
        switch status {
        case 429: return .quota
        case 404: return .missing
        case 409: return .needsEpisode
        case 400..<500:
            guard let m = text(inner?["message"]) ?? text(root?["message"]) ?? text(root?["error"]) else { return .failed }
            return .rejected(String(m.prefix(200)))
        default: return .failed
        }
    }

    static func parseTitles(_ data: Data) throws -> [SubtitleTitle] {
        guard let root = object(data), let rows = root["results"] as? [JSON] else { throw SubDLError.failed }
        var seen = Set<String>()
        return rows.compactMap { r in
            guard let id = identifier(r["sd_id"]) ?? identifier(r["imdb_id"]), let name = text(r["name"]) ?? text(r["original_name"]), seen.insert(id).inserted else { return nil }
            let imdb = text(r["imdb_id"]).flatMap { $0.range(of: "\\Att[0-9]+\\z", options: .regularExpression) == nil ? nil : $0 }
            let original = text(r["original_name"])
            // Ismeretlen típusnál nem tudni, évad kell-e hozzá; a film a gyakoribb.
            return SubtitleTitle(id: id, imdbID: imdb, name: name, originalName: original == name ? nil : original, year: number(r["year"]),
                                 series: ["tv", "series", "show"].contains(text(r["type"])?.lowercased() ?? ""), count: number(r["subtitles_count"]))
        }
    }

    static func parseSearch(_ data: Data, _ q: SubtitleQuery, _ language: Subtitle.Language) throws -> [Subtitle] {
        guard let root = object(data) else { throw SubDLError.failed }
        guard let rows = root["subtitles"] as? [JSON] else {
            // A „nincs ilyen film” is lehet sikertelen állapotú válasz.
            if root["subtitles"] is NSNull || flag(root["status"]) != nil || root["results"] != nil { return [] }
            throw SubDLError.failed
        }
        var seen = Set<String>()
        return rows.compactMap { row -> Subtitle? in
            /// Kiírt nyelv nélkül az számít, amit kértünk.
            func fits(_ r: JSON) -> Bool { (text(r["language"]) ?? text(r["lang"])).map { Subtitle.Language($0) == language } ?? true }
            guard fits(row) else { return nil }
            let url = link(row["url"])
            let releases = (row["releases"] as? [Any] ?? []).compactMap { text($0) ?? text(($0 as? JSON)?["release_name"]) ?? text(($0 as? JSON)?["name"]) }
            guard let name = text(row["release_name"]) ?? releases.first ?? text(row["name"]) else { return nil }
            let raw = row["unpack_files"] as? [JSON]
            var s = Subtitle(nID: identifier(row["n_id"]) ?? url.flatMap { identifier($0.pathComponents.dropFirst(2).first?.replacingOccurrences(of: ".zip", with: "")) },
                             name: name, releases: releases + [text(row["name"])].compactMap { $0 }, language: language,
                             hearingImpaired: flag(row["hi"]) ?? false, fullSeason: flag(row["full_season"]) ?? false,
                             files: raw.flatMap { $0.isEmpty ? nil : $0.count }, season: number(row["season"]), episodes: range(row), url: url)
            guard s.nID != nil || s.url != nil else { return nil }
            let files = (raw ?? []).compactMap { f -> Subtitle? in
                guard fits(f), let id = identifier(f["file_n_id"]), let url = link(f["url"]) else { return nil }
                var one = s
                one.fileID = id
                one.url = url
                one.fileName = text(f["name"])
                one.releases += [text(f["release_name"]), text(f["name"])].compactMap { $0 }
                one.hearingImpaired = flag(f["hi"]) ?? s.hearingImpaired
                one.fullSeason = false
                one.files = 1
                one.season = number(f["season"]) ?? s.season
                one.episodes = range(f)
                return one
            }
            guard let picked = q.pick(s, files: files), seen.insert(picked.id).inserted else { return nil }
            s = picked
            if !q.release.isEmpty { s.score = SubtitleMatch.score(release: q.release, candidates: [s.name] + s.releases) }
            return s
        }
    }

    static func parseQuota(_ data: Data) -> TranslationQuota {
        guard let root = object(data), let usage = root["usage"] as? JSON, let ai = usage["ai"] as? JSON, let t = ai["translations"] as? JSON else { return .init() }
        let q = t["quota"] as? JSON, limit = number(q?["limit"]), used = number(q?["used"])
        let remaining = number(q?["remaining"]) ?? (limit != nil && used != nil ? limit! - used! : nil)
        return TranslationQuota(eligible: flag(t["eligible"]), remaining: remaining.flatMap { $0 >= 0 ? $0 : nil }, limit: limit)
    }

    static func parseJob(_ data: Data) throws -> TranslationJob {
        guard let root = object(data) else { throw SubDLError.failed }
        let job = root["job"] as? JSON ?? root
        guard let id = identifier(root["request_id"]) ?? identifier(job["request_id"]) ?? identifier(job["id"]) else { throw SubDLError.failed }
        let status = text(job["status"])?.lowercased() ?? ""
        let phase: TranslationJob.Phase = flag(job["download_ready"]) == true ? .ready : ["failed", "aborted"].contains(status) ? .failed : .running
        let percent = number(job["progress"]) ?? number((job["progress"] as? JSON)?["percent"])
        return TranslationJob(id: id, phase: phase, progress: percent.flatMap { (0...100).contains($0) ? $0 : nil })
    }
}

/// A SubDL felülete. A kulcsot csak a memóriában tartja, hibaüzenetbe és naplóba sosem kerül.
public actor SubDLClient {
    public typealias Transport = @Sendable (URLRequest) async throws -> (Data, Int)
    private let transport: Transport
    private var key: String?
    public init(transport: @escaping Transport) { self.transport = transport }

    public func setKey(_ k: String?) { key = k }

    /// Előbb a magyarok, utána az angolok, nyelven belül a legjobban illő elöl.
    public func search(_ q: SubtitleQuery) async throws -> [Subtitle] {
        var out: [Subtitle] = []
        // Nyelvenként külön kérdez, hogy a sok angol ne szorítsa ki a magyart a legfeljebb 30 találatból.
        for language in q.languages {
            for extra in q.attempts {
                var found: [Subtitle] = []
                do { found = try SubDL.parseSearch(try await send { SubDL.search(q, language, extra, key: $0) }, q, language) } catch SubDLError.missing {}
                guard !found.isEmpty else { continue }
                out += found.enumerated().sorted { ($1.element.score, $0.offset) < ($0.element.score, $1.offset) }.map(\.element)
                break
            }
        }
        return out
    }

    public func titles(_ text: String, series: Bool?) async throws -> [SubtitleTitle] {
        do { return try SubDL.parseTitles(try await send { SubDL.titles(text, series: series, key: $0) }) } catch SubDLError.missing { return [] }
    }

    public func download(_ s: Subtitle) async throws -> Data {
        guard s.url != nil || s.nID != nil else { throw SubDLError.missing }
        return try await send { SubDL.download(s, key: $0)! }
    }

    public func quota() async throws -> TranslationQuota {
        SubDL.parseQuota(try await send { SubDL.request(SubDL.api.appendingPathComponent("me"), key: $0) })
    }

    /// Sosem próbálja újra magától, mert minden új fordítás a keretet fogyasztja.
    public func startTranslation(of s: Subtitle) async throws -> TranslationJob {
        guard s.isTranslatable, let n = s.nID else { throw SubDLError.needsEpisode }
        var body = ["n_id": n, "target_language": "HU"]
        body["file_n_id"] = s.fileID
        return try SubDL.parseJob(try await send { SubDL.request(SubDL.api.appendingPathComponent("ai/translations"), key: $0, body: body) })
    }

    public func translation(_ id: String) async throws -> TranslationJob {
        try SubDL.parseJob(try await send { SubDL.translation(id, key: $0) })
    }

    public func translatedFile(_ id: String) async throws -> Data { try await send { SubDL.translation(id, "download", key: $0) } }

    private func send(_ request: (String) -> URLRequest) async throws -> Data {
        guard let key else { throw SubDLError.noKey }
        let data: Data, status: Int
        do { (data, status) = try await transport(request(key)) } catch let e as SubtitleFileError { throw e } catch {
            // Az eredeti hiba a kérés adatait is tartalmazhatja.
            let offline: Set<URLError.Code> = [.notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .dnsLookupFailed, .internationalRoamingOff, .dataNotAllowed]
            throw (error as? URLError).map { offline.contains($0.code) } == true ? SubDLError.offline : .failed
        }
        guard (200..<300).contains(status) else { throw SubDL.failure(status, data) }
        return data
    }
}
