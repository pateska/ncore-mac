import Foundation

public enum JellyfinError: LocalizedError, Equatable {
    case badAddress, unreachable, notJellyfin, unauthorized, quickConnectOff, codeExpired, badLogin, redirected(String), failed(Int)
    public var errorDescription: String? {
        switch self {
        case .badAddress: "Ez nem érvényes szervercím."
        case .unreachable: "A Jellyfin-szerver most nem érhető el."
        case .notJellyfin: "Ezen a címen nem Jellyfin-szerver válaszol."
        case .unauthorized: "Újra csatlakozni kell a Jellyfinhez."
        case .quickConnectOff: "A gyors csatlakozás ki van kapcsolva a szerveren."
        case .codeExpired: "A kód lejárt. Kérj újat."
        case .badLogin: "A Jellyfin nem fogadta el a nevet vagy a jelszót."
        case .redirected(let to): "A szerver másik címre irányít: \(to). Ezt a címet add meg."
        case .failed(let code): "A Jellyfin hibát jelzett (\(code))."
        }
    }
}

/// A szerver címe, ahogy a felhasználó megadta, kiegészítve.
public struct JellyfinAddress: Equatable, Sendable {
    public let url: URL

    /// Séma nélkül helyi címnél http, máshol https.
    public init?(_ text: String) {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if !s.contains("://") {
            guard let host = URLComponents(string: "http://" + s)?.host else { return nil }
            s = (Self.isLocal(host) ? "http://" : "https://") + s
        }
        guard var c = URLComponents(string: s), ["http", "https"].contains(c.scheme?.lowercased() ?? ""), let host = c.host, !host.isEmpty, c.user == nil, c.password == nil else { return nil }
        c.scheme = c.scheme?.lowercased()
        (c.query, c.fragment) = (nil, nil)
        // A böngészőből másolt cím végén ott lehet a webes felület útvonala.
        var path = c.path
        if let r = path.range(of: "/web(/.*)?$", options: .regularExpression) { path.removeSubrange(r) }
        while path.hasSuffix("/") { path.removeLast() }
        c.path = path
        guard let url = c.url else { return nil }
        self.url = url
    }

    /// Titkosítatlanul, a helyi hálózaton kívülre menne-e a belépési kulcs.
    public var isExposed: Bool { url.scheme == "http" && !Self.isLocal(url.host ?? "") }

    static func isLocal(_ host: String) -> Bool {
        let h = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if h == "localhost" || h.hasSuffix(".local") || h.hasSuffix(".lan") || h.hasSuffix(".home.arpa") { return true }
        if h.contains(":") { return h == "::1" || h.range(of: "^(fe[89ab]|f[cd])", options: .regularExpression) != nil }
        let p = h.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        if p.count == 4, let a = p[0], let b = p[1], p.allSatisfy({ $0.map { (0...255).contains($0) } ?? false }) {
            return a == 10 || a == 127 || (a == 172 && (16...31).contains(b)) || (a == 192 && b == 168) || (a == 169 && b == 254)
        }
        // Pont nélküli név csak a helyi hálózaton létezhet.
        return !h.contains(".")
    }
}

/// Csak olvas: a bejelentkezésen és a kijelentkezésen kívül semmit nem küld a szervernek.
public struct JellyfinClient: Sendable {
    public typealias Transport = @Sendable (URLRequest) async throws -> (Data, Int, String?)
    public struct Session: Codable, Equatable, Sendable {
        public var address: URL
        public var userID: String
        public var userName: String
        public var serverName: String
    }
    public struct QuickConnect: Equatable, Sendable { public var secret: String; public var code: String }
    public struct Next: Equatable, Sendable {
        public var series: MediaIDs
        public var episode: Episode
        public var name: String
        public var played: Date?
    }

    let address: URL
    let device: String
    let version: String
    let token: String?
    let transport: Transport
    static let pageSize = 400

    public init(address: URL, device: String, version: String, token: String? = nil, transport: @escaping Transport) {
        (self.address, self.device, self.version, self.token, self.transport) = (address, device, version, token, transport)
    }

    public func with(token: String) -> JellyfinClient { JellyfinClient(address: address, device: device, version: version, token: token, transport: transport) }

    // MARK: Belépés

    public func serverName() async throws -> String {
        struct Info: Decodable { var ServerName: String?; var Version: String?; var Id: String? }
        let data: Data
        do { data = try await send("System/Info/Public") } catch JellyfinError.failed { throw JellyfinError.notJellyfin }
        guard let i = try? JSONDecoder().decode(Info.self, from: data), i.Id != nil, i.Version != nil else { throw JellyfinError.notJellyfin }
        return i.ServerName ?? "Jellyfin"
    }

    public func startQuickConnect() async throws -> QuickConnect {
        struct Result: Decodable { var Secret: String; var Code: String }
        let enabled = try await send("QuickConnect/Enabled")
        guard String(decoding: enabled, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "true" else { throw JellyfinError.quickConnectOff }
        do {
            let r: Result = try decode(try await send("QuickConnect/Initiate", method: "POST"))
            return QuickConnect(secret: r.Secret, code: r.Code)
        } catch JellyfinError.unauthorized { throw JellyfinError.quickConnectOff }
    }

    /// Jóváhagyták-e már a kódot.
    public func isApproved(_ q: QuickConnect) async throws -> Bool {
        struct Result: Decodable { var Authenticated: Bool }
        do {
            let r: Result = try decode(try await send("QuickConnect/Connect", [("secret", q.secret)]))
            return r.Authenticated
        } catch JellyfinError.failed(404) { throw JellyfinError.codeExpired } catch JellyfinError.unauthorized { throw JellyfinError.quickConnectOff }
    }

    public func signIn(_ q: QuickConnect, serverName: String) async throws -> (Session, token: String) {
        try await authenticate("Users/AuthenticateWithQuickConnect", ["Secret": q.secret], serverName)
    }

    public func signIn(user: String, password: String, serverName: String) async throws -> (Session, token: String) {
        do { return try await authenticate("Users/AuthenticateByName", ["Username": user, "Pw": password], serverName) } catch JellyfinError.unauthorized { throw JellyfinError.badLogin }
    }

    private func authenticate(_ path: String, _ body: [String: String], _ serverName: String) async throws -> (Session, token: String) {
        struct Result: Decodable { struct User: Decodable { var Id: String; var Name: String? }; var AccessToken: String; var User: User }
        let r: Result = try decode(try await send(path, method: "POST", body: try JSONEncoder().encode(body)))
        return (Session(address: address, userID: r.User.Id, userName: r.User.Name ?? "", serverName: serverName), r.AccessToken)
    }

    public func signOut() async throws { _ = try await send("Sessions/Logout", method: "POST") }

    // MARK: Olvasás

    private struct Item: Decodable {
        struct Data: Decodable { var Played: Bool?; var LastPlayedDate: String? }
        var Id: String
        var Name: String?, OriginalTitle: String?, ProductionYear: Int?, `Type`: String?
        var ProviderIds: [String: String?]?
        var SeriesId: String?, SeriesName: String?
        var ParentIndexNumber: Int?, IndexNumber: Int?, IndexNumberEnd: Int?
        var UserData: Data?

        var ids: MediaIDs {
            // A kulcsok kis- és nagybetűi változhatnak.
            func id(_ k: String) -> String? { ProviderIds?.first { $0.key.lowercased() == k }?.value }
            return MediaIDs(imdb: id("imdb"), tmdb: id("tmdb").flatMap { Int($0) }, titles: [Name ?? "", OriginalTitle ?? ""], year: ProductionYear)
        }
        var episodes: [Episode] {
            guard let s = ParentIndexNumber, let a = IndexNumber else { return [] }
            let b = IndexNumberEnd ?? a
            return (b > a && b - a < 50 ? a...b : a...a).map { Episode(s, $0) }
        }
    }
    private struct Page: Decodable {
        /// Egy hibás elem ne vigye magával az egész oldalt.
        struct Lossy: Decodable {
            let item: Item?
            init(from d: Decoder) { item = try? Item(from: d) }
        }
        var Items: [Lossy]
        var TotalRecordCount: Int?
        var items: [Item] { Items.compactMap(\.item) }
    }

    /// Minden megnézett film és rész. Csak akkor tér vissza, ha az összes oldal megjött.
    public func watched(user: String) async throws -> [WatchEvent] { try await history(user: user).events }

    /// A `skipped` azoknak a megnézett elemeknek a száma, amelyeket hiányos vagy hibás adat miatt nem lehetett felhasználni.
    public func history(user: String) async throws -> (events: [WatchEvent], skipped: Int) {
        let base = [("userId", user), ("recursive", "true"), ("enableImages", "false")]
        var bad = 0
        let played = try await pages("Items", bad: &bad, base + [("isPlayed", "true"), ("includeItemTypes", "Movie,Episode"), ("fields", "ProviderIds,OriginalTitle"), ("enableUserData", "true"), ("sortBy", "DateCreated"), ("sortOrder", "Ascending")])
        let series = try await self.series(user)
        let found = played.map { i -> [WatchEvent] in
            guard i.UserData?.Played == true else { return [] }
            let date = i.UserData?.LastPlayedDate.flatMap(Self.date)
            if i.`Type` == "Movie" { return !i.ids.isKnown ? [] : [WatchEvent(ids: i.ids, date: date, item: i.Id)] }
            guard i.`Type` == "Episode" else { return [] }
            // A rész saját azonosítói nem a sorozatéi.
            let ids = i.SeriesId.flatMap { series[$0] } ?? MediaIDs(titles: [i.SeriesName ?? ""])
            return !ids.isKnownSeries ? [] : i.episodes.map { WatchEvent(ids: ids, episode: $0, date: date, item: i.Id) }
        }
        return (found.flatMap { $0 }, bad + found.filter(\.isEmpty).count)
    }

    private func series(_ user: String) async throws -> [String: MediaIDs] {
        let all = try await pages("Items", [("userId", user), ("recursive", "true"), ("enableImages", "false"), ("includeItemTypes", "Series"), ("fields", "ProviderIds,OriginalTitle"), ("sortBy", "DateCreated"), ("sortOrder", "Ascending")])
        return Dictionary(all.map { ($0.Id, $0.ids) }, uniquingKeysWith: { a, _ in a })
    }

    /// A felsorolt elemek közül a könyvtárban meglévők állapota. A törölt elemek egyszerűen kimaradnak.
    public func state(of items: [String], user: String) async throws -> (played: Set<String>, unplayed: Set<String>) {
        var played = Set<String>(), unplayed = Set<String>()
        for start in stride(from: 0, to: items.count, by: 60) {
            let part = items[start..<min(start + 60, items.count)]
            let page: Page = try decode(try await send("Items", [("userId", user), ("ids", part.joined(separator: ",")), ("enableImages", "false"), ("enableUserData", "true")]))
            for i in page.items where part.contains(i.Id) {
                switch i.UserData?.Played {
                case true?: played.insert(i.Id)
                case false?: unplayed.insert(i.Id)
                case nil: break
                }
            }
        }
        return (played, unplayed)
    }

    /// A könyvtár következő részei, és amelyik részt félbehagyta.
    public func progress(user: String) async throws -> (next: [Next], started: [Next]) {
        let base = [("userId", user), ("fields", "ProviderIds"), ("enableImages", "false"), ("enableUserData", "true")]
        let next = try await pages("Shows/NextUp", base + [("enableResumable", "true")])
        let started: [Item]
        // A régebbi szervereken nincs ilyen lekérés.
        do { started = try await pages("UserItems/Resume", base + [("mediaTypes", "Video"), ("includeItemTypes", "Episode")]) } catch JellyfinError.failed(404) { started = [] }
        guard !next.isEmpty || !started.isEmpty else { return ([], []) }
        // Azonosítók nélkül, cím szerint is jobb, mint ha kimaradna a sorozat.
        let series: [String: MediaIDs]
        do { series = try await self.series(user) } catch JellyfinError.unauthorized { throw JellyfinError.unauthorized } catch is CancellationError { throw CancellationError() } catch { series = [:] }
        func convert(_ items: [Item]) -> [Next] {
            items.compactMap { i in
                guard let e = i.episodes.first else { return nil }
                let ids = i.SeriesId.flatMap { series[$0] } ?? MediaIDs(titles: [i.SeriesName ?? ""])
                return ids.isKnownSeries ? Next(series: ids, episode: e, name: i.Name ?? "", played: i.UserData?.LastPlayedDate.flatMap(Self.date)) : nil
            }
        }
        return (convert(next), convert(started))
    }

    private func pages(_ path: String, _ params: [(String, String)]) async throws -> [Item] {
        var bad = 0
        return try await pages(path, bad: &bad, params)
    }

    private func pages(_ path: String, bad: inout Int, _ params: [(String, String)]) async throws -> [Item] {
        var out: [Item] = [], ids = Set<String>(), start = 0
        for _ in 0..<500 {
            let page: Page = try decode(try await send(path, params + [("startIndex", String(start)), ("limit", String(Self.pageSize))]))
            bad += page.Items.count - page.items.count
            out += page.items.filter { ids.insert($0.Id).inserted }
            start += page.Items.count
            guard let total = page.TotalRecordCount, total > 0 || page.Items.isEmpty else { throw JellyfinError.notJellyfin }
            if start >= total { return out }
            // Kevesebb jött, mint amennyit ígért: a részleges lista nem számít.
            guard !page.Items.isEmpty else { throw JellyfinError.unreachable }
        }
        throw JellyfinError.unreachable
    }

    /// „2026-12-30T18:10:00.1234567Z”; a tizedesek száma változó.
    static func date(_ s: String) -> Date? {
        let plain = s.replacingOccurrences(of: "\\.[0-9]+", with: "", options: .regularExpression)
        let d = ISO8601DateFormatter().date(from: plain.range(of: "(Z|[+-][0-9]{2}:[0-9]{2})$", options: .regularExpression) == nil ? plain + "Z" : plain)
        return d.flatMap { $0 > WatchMark.unknownDate ? $0 : nil }
    }

    // MARK: Kérés

    static func authorization(device: String, version: String, token: String?) -> String {
        var allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        allowed.insert(charactersIn: "-._~")
        // A szerver URL-kódolásból olvassa az értékeket.
        return "MediaBrowser " + ([("Client", "nCore Mac"), ("Device", "Mac"), ("DeviceId", device), ("Version", version)] + (token.map { [("Token", $0)] } ?? []))
            .map { "\($0.0)=\"\($0.1.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")\"" }.joined(separator: ", ")
    }

    private func decode<T: Decodable>(_ data: Data) throws -> T {
        do { return try JSONDecoder().decode(T.self, from: data) } catch { throw JellyfinError.notJellyfin }
    }

    private func send(_ path: String, _ params: [(String, String)] = [], method: String = "GET", body: Data? = nil) async throws -> Data {
        guard var c = URLComponents(url: address.appendingPathComponent(path), resolvingAgainstBaseURL: false) else { throw JellyfinError.badAddress }
        if !params.isEmpty {
            c.queryItems = params.map { URLQueryItem(name: $0.0, value: $0.1) }
            c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        guard let url = c.url else { throw JellyfinError.badAddress }
        var r = URLRequest(url: url, timeoutInterval: 20)
        r.httpMethod = method
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        r.setValue(Self.authorization(device: device, version: version, token: token), forHTTPHeaderField: "Authorization")
        if let body {
            r.httpBody = body
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, status, location): (Data, Int, String?)
        do { (data, status, location) = try await transport(r) } catch is CancellationError { throw CancellationError() } catch {
            // Az eredeti hiba a címet is tartalmazná.
            try Task.checkCancellation()
            throw JellyfinError.unreachable
        }
        switch status {
        case 200..<300: return data
        case 300..<400:
            let to = location.flatMap { URL(string: $0, relativeTo: url)?.absoluteURL }
            var base = to.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
            base?.query = nil
            base?.fragment = nil
            if let p = base?.path, p.hasSuffix("/" + path) { base?.path = String(p.dropLast(path.count + 1)) }
            throw JellyfinError.redirected(base?.string ?? "ismeretlen")
        case 401: throw JellyfinError.unauthorized
        case 502, 503, 504: throw JellyfinError.unreachable
        default: throw JellyfinError.failed(status)
        }
    }
}
