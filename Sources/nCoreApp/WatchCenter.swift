import Foundation
import NCoreKit

/// Egy sorozat következő megnézendő része.
struct UpNext: Identifiable, Equatable {
    var ids: MediaIDs
    var episode: Episode
    var name: String
    /// A TMDB adata; borítóhoz és a kereséshez kell, hiányozhat.
    var film: TMDB.Film?
    var id: String { "sorozat:\(ids.imdb ?? ids.tmdb.map(String.init) ?? ids.title)" }
    var title: String { film?.title ?? ids.title }
    /// A kiadások kereséséhez; TMDB-adat nélkül az azonosító és a cím is elég.
    var searchFilm: TMDB.Film { film ?? TMDB.Film(ids) }
}

/// Mit látott már a felhasználó: helyi tároló, a Jellyfinből frissítve. A Jellyfinbe sosem ír.
@MainActor
final class WatchCenter: ObservableObject {
    enum Login: Equatable {
        case checking
        /// Titkosítatlan, nem helyi cím; csak megerősítés után megy tovább.
        case exposed(JellyfinAddress)
        case code(JellyfinClient.QuickConnect)
        /// A szerveren nincs gyors csatlakozás, név és jelszó kell.
        case password
    }

    /// Külső szolgáltatások, tesztben kicserélhetők.
    struct Outside {
        var transport: JellyfinClient.Transport = Services.jellyfin
        var readToken: @Sendable () -> String? = { Keychain.read(.jellyfin) }
        var writeToken: @Sendable (String?) -> Bool = { Keychain.write($0, to: .jellyfin) }
        var find: @Sendable (String) async throws -> TMDB.Film? = { try await Services.tmdb.film(imdbID: $0) }
        var series: @Sendable (Int) async throws -> TMDB.SeriesInfo = { try await Services.tmdb.series($0) }
        var episodes: @Sendable (Int, Int) async throws -> [TMDB.EpisodeInfo] = { try await Services.tmdb.episodes(series: $0, season: $1) }
        var now: @Sendable () -> Date = { Date() }
        var pollEvery: Duration = .seconds(3)
    }

    @Published private(set) var store: WatchedStore
    /// Minden változásnál nő, erre frissül a Folytatás.
    @Published private(set) var revision = 0

    @Published private(set) var session: JellyfinClient.Session?
    @Published private(set) var needsReconnect = false
    /// A legutóbbi frissítés hibája; csak a Beállításokban látszik.
    @Published private(set) var syncError: String?
    @Published private(set) var syncing = false
    @Published private(set) var lastSync: Date?
    @Published private(set) var login: Login?
    @Published private(set) var loginError: String?

    @Published private(set) var upNext: [UpNext] = []
    @Published private(set) var upNextLoading = false
    @Published private(set) var upNextError: String?
    @Published private(set) var upNextHasMore = false
    @Published private(set) var upNextLoaded = false

    /// Egy évad leadott részei, „tmdb|évad” szerint.
    @Published private var aired: [String: [Int]] = [:]

    private let outside: Outside
    private let defaults: UserDefaults
    private var token: String?
    private var usesTMDB = false
    private var lastAttempt: Date?
    private var loginTask: Task<Void, Never>?
    private var loginClient: (client: JellyfinClient, server: String)?
    private var syncTask: Task<Void, Never>?
    private var upNextTask: Task<Void, Never>?
    private var queue: [Candidate] = []
    private var packTask: Task<Void, Never>?
    private var packsAsked: Set<String> = []
    private var airedDay: Day?
    private var tmdbIDs: [String: Int] = [:]
    static let sessionKey = "jellyfinSession", deviceKey = "jellyfinDevice", interval: TimeInterval = 15 * 60
    static let batch = 24

    init(directory: URL = Services.support, defaults: UserDefaults = .standard, outside: Outside = Outside()) {
        store = WatchedStore(directory: directory)
        self.defaults = defaults
        self.outside = outside
        session = defaults.data(forKey: Self.sessionKey).flatMap { try? JSONDecoder().decode(JellyfinClient.Session.self, from: $0) }
    }

    func start() async {
        guard session != nil, token == nil else { return }
        let read = outside.readToken
        let t = await Task.detached { read() }.value
        guard session != nil, token == nil else { return }
        token = t
        if t == nil { needsReconnect = true } else { sync() }
    }

    func useTMDB(_ on: Bool) {
        usesTMDB = on
        packsAsked = []
        revision += 1
    }

    // MARK: Csatlakozás

    private func client(_ address: URL, token: String? = nil) -> JellyfinClient {
        let device = defaults.string(forKey: Self.deviceKey) ?? {
            let new = UUID().uuidString
            defaults.set(new, forKey: Self.deviceKey)
            return new
        }()
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        return JellyfinClient(address: address, device: device, version: version, token: token, transport: outside.transport)
    }

    func connect(_ text: String) {
        loginError = nil
        guard let address = JellyfinAddress(text) else { loginError = JellyfinError.badAddress.localizedDescription; return }
        if address.isExposed { login = .exposed(address) } else { connect(address) }
    }

    func connect(_ address: JellyfinAddress) {
        loginTask?.cancel()
        loginError = nil
        login = .checking
        let client = client(address.url)
        loginTask = Task {
            do {
                let name = try await client.serverName()
                guard !Task.isCancelled else { return }
                loginClient = (client, name)
                let q: JellyfinClient.QuickConnect
                do { q = try await client.startQuickConnect() } catch JellyfinError.quickConnectOff {
                    if !Task.isCancelled { login = .password }
                    return
                }
                guard !Task.isCancelled else { return }
                login = .code(q)
                try await wait(for: q, client, name)
            } catch { fail(error) }
        }
    }

    private func wait(for q: JellyfinClient.QuickConnect, _ client: JellyfinClient, _ name: String) async throws {
        var failures = 0
        while true {
            try await Task.sleep(for: outside.pollEvery)
            do {
                if try await client.isApproved(q) { break }
                failures = 0
            } catch JellyfinError.unreachable where failures < 5 {
                // Egy rövid hálózati hiba ne dobja el a kódot.
                failures += 1
            }
        }
        try Task.checkCancellation()
        try finish(try await client.signIn(q, serverName: name))
    }

    func signIn(user: String, password: String) {
        guard let (client, name) = loginClient, login == .password else { return }
        loginError = nil
        loginTask?.cancel()
        loginTask = Task {
            do { try finish(try await client.signIn(user: user, password: password, serverName: name)) } catch {
                guard !Task.isCancelled else { return }
                loginError = error.localizedDescription
            }
        }
    }

    private func finish(_ r: (JellyfinClient.Session, token: String)) throws {
        try Task.checkCancellation()
        guard outside.writeToken(r.token) else {
            login = nil
            loginError = "A belépési kulcsot nem sikerült a kulcskarikába menteni."
            return
        }
        (session, token, needsReconnect, syncError, lastSync) = (r.0, r.token, false, nil, nil)
        defaults.set(try? JSONEncoder().encode(r.0), forKey: Self.sessionKey)
        (login, loginClient) = (nil, nil)
        syncTask?.cancel()
        syncing = false
        sync()
    }

    private func fail(_ error: Error) {
        guard !Task.isCancelled else { return }
        login = nil
        loginError = error.localizedDescription
    }

    func cancelLogin() {
        loginTask?.cancel()
        (login, loginError, loginClient) = (nil, nil, nil)
    }

    /// A szerveren is kijelentkezik. A helyi jelölések csak kérésre törlődnek.
    func disconnect(removingMarks: Bool) {
        syncTask?.cancel()
        if let session, let token {
            let client = client(session.address, token: token)
            Task { try? await client.signOut() }
        }
        _ = outside.writeToken(nil)
        defaults.removeObject(forKey: Self.sessionKey)
        (session, token, needsReconnect, syncError, lastSync, lastAttempt, syncing) = (nil, nil, false, nil, nil, nil, false)
        if removingMarks { edit { try $0.remove(.jellyfin) } }
        revision += 1
    }

    // MARK: Frissítés

    /// Az app előtérbe kerülésekor; legfeljebb negyedóránként kérdez.
    func activate() {
        // Naponta újra megnézi, hány rész ment le a még futó évadokból.
        let today = Day(outside.now())
        if airedDay != today {
            if airedDay != nil { (aired, packsAsked) = ([:], []); revision += 1 }
            airedDay = today
        }
        if lastAttempt.map({ abs(outside.now().timeIntervalSince($0)) >= Self.interval }) ?? true { sync() }
    }

    func sync() {
        guard let session, let token, !syncing, !needsReconnect else { return }
        lastAttempt = outside.now()
        syncing = true
        let client = client(session.address, token: token)
        syncTask = Task {
            do {
                let events = try await client.watched(user: session.userID)
                let missing = store.missingItems(from: events)
                // Ha ez a kérés nem sikerül, a régi jelölések maradnak.
                let state = missing.isEmpty ? nil : try? await client.state(of: missing, user: session.userID)
                guard !Task.isCancelled else { return }
                var next = store
                try next.add(events, from: .jellyfin)
                if let state { try next.drop(unplayed: state.unplayed, played: state.played.union(events.compactMap(\.item))) }
                if next != store { store = next; revision += 1 }
                syncError = nil
                lastSync = outside.now()
            } catch {
                guard !Task.isCancelled else { return }
                if error as? JellyfinError == .unauthorized { needsReconnect = true }
                syncError = error.localizedDescription
            }
            syncing = false
        }
    }

    // MARK: Jelölések

    @discardableResult
    private func edit(_ change: (inout WatchedStore) throws -> Void) -> String? {
        do {
            var next = store
            try change(&next)
            if next != store { store = next; revision += 1 }
            return nil
        } catch { return "Nem sikerült menteni: \(error.localizedDescription)" }
    }

    /// Hibánál vagy visszavonásnál a kiírandó üzenetet adja.
    func setSeen(_ seen: Bool, _ ids: MediaIDs, _ episodes: [Episode]) -> String? {
        let others = (episodes.isEmpty ? [store.mark(ids, nil)] : episodes.map { store.mark(ids, $0) }).compactMap { $0?.sources }.reduce(into: Set<WatchMark.Source>()) { $0.formUnion($1) }
        if let error = edit({ try $0.setSeen(seen, ids, episodes, now: outside.now()) }) { return error }
        guard !seen, others.contains(.jellyfin) else { return nil }
        return "Itt már nem számít megnézettnek. A Jellyfinben nem változott semmi."
    }

    func hide(_ hidden: Bool, _ ids: MediaIDs) -> String? {
        let error = edit { try $0.hide(hidden, ids) }
        if hidden, error == nil { upNext.removeAll { $0.ids == ids } }
        return error
    }

    func add(_ i: TraktImport) -> String? { edit { try $0.add(i.events, from: .trakt) } }
    func removeImport() -> String? { edit { try $0.remove(.trakt) } }

    func isSeen(_ t: Torrent, imdbID: String?) -> Bool {
        guard !store.isEmpty, let target = WatchTarget(t) else { return false }
        let ids = MediaIDs(t, imdbID: imdbID)
        switch target {
        case .film: return store.isSeen(ids, nil)
        case .episodes(let e):
            guard let s = store.series.find(ids) else { return false }
            return e.allSatisfy { s[$0]?.isSeen == true }
        case .seasons(let range):
            guard let s = store.series.find(ids), let id = tmdbID(s.ids) else { return false }
            return range.allSatisfy { n in
                guard let all = aired["\(id)|\(n)"], !all.isEmpty else { return false }
                return all.allSatisfy { s[Episode(n, $0)]?.isSeen == true }
            }
        }
    }

    func isSeen(_ f: TMDB.Film) -> Bool { !f.series && store.isSeen(MediaIDs(f), nil) }

    private func tmdbID(_ ids: MediaIDs) -> Int? { ids.tmdb ?? ids.imdb.flatMap { tmdbIDs[$0] } }

    /// Egy évadcsomaghoz tudni kell, hány rész ment már le. Csak elkezdett évadhoz kérdez, egyszerre egyet.
    func prepare(_ t: Torrent, imdbID: String?) {
        guard let (s, range) = startedSeason(t, imdbID) else { return }
        let key = "\(s.ids.imdb ?? s.ids.tmdb.map(String.init) ?? "")|\(range)"
        guard packsAsked.insert(key).inserted else { return }
        let before = packTask
        packTask = Task {
            await before?.value
            do {
                guard let id = try await findTMDB(s.ids) else { return }
                for n in range where aired["\(id)|\(n)"] == nil {
                    let today = Day(outside.now())
                    aired["\(id)|\(n)"] = try await outside.episodes(id, n).filter { $0.aired.map { $0 <= today } ?? false }.map(\.number)
                }
            } catch { packsAsked.remove(key) }
        }
    }

    func needsSeason(_ t: Torrent, imdbID: String?) -> Bool { startedSeason(t, imdbID) != nil }

    private func startedSeason(_ t: Torrent, _ imdbID: String?) -> (WatchedSeries, ClosedRange<Int>)? {
        guard usesTMDB, !store.series.entries.isEmpty, case .seasons(let range)? = WatchTarget(t), range.count <= 30, let s = store.series.find(MediaIDs(t, imdbID: imdbID)) else { return nil }
        let started = Set(s.seen.map(\.season))
        return range.allSatisfy(started.contains) ? (s, range) : nil
    }

    private func findTMDB(_ ids: MediaIDs) async throws -> Int? {
        if let id = tmdbID(ids) { return id }
        guard let imdb = ids.imdb, let film = try await outside.find(imdb), film.series else { return nil }
        tmdbIDs[imdb] = film.number
        return film.number
    }

    // MARK: Folytatás

    private struct Candidate { var ids: MediaIDs; var highest: Episode?; var jellyfin: JellyfinClient.Next? }

    var hidden: [WatchedSeries] { store.series.entries.filter(\.hidden).sorted { $0.ids.title < $1.ids.title } }
    /// Van-e miből folytatni.
    var hasSource: Bool { session != nil || store.series.entries.contains { $0.highest != nil } }
    var lacksTMDB: Bool { !usesTMDB }

    /// Csak a lap megnyitásakor fut. A régi lista addig látszik, amíg az új el nem készül.
    func loadUpNext() {
        upNextTask?.cancel()
        upNextLoading = true
        upNextError = nil
        upNextTask = Task {
            var next: [JellyfinClient.Next] = [], note: String?
            if let session, let token, !needsReconnect {
                do { next = try await client(session.address, token: token).nextUp(user: session.userID) } catch {
                    guard !Task.isCancelled else { return }
                    if error as? JellyfinError == .unauthorized { needsReconnect = true }
                    note = error.localizedDescription
                }
            }
            guard !Task.isCancelled else { return }
            queue = candidates(next)
            await loadBatch(replacing: true, note)
        }
    }

    func loadMoreUpNext() {
        guard !upNextLoading, upNextHasMore else { return }
        upNextLoading = true
        upNextTask = Task { await loadBatch(replacing: false, nil) }
    }

    /// A legutóbb nézett sorozat van elöl.
    private func candidates(_ next: [JellyfinClient.Next]) -> [Candidate] {
        var rest = next
        let known = store.series.entries.filter { $0.highest != nil }.sorted { $0.latest > $1.latest }.compactMap { s -> Candidate? in
            let i = rest.firstIndex { store.series.find($0.series)?.ids == s.ids }
            let n = i.map { rest.remove(at: $0) }
            return s.hidden ? nil : Candidate(ids: s.ids, highest: s.highest, jellyfin: n.flatMap { s[$0.episode]?.isSeen == true ? nil : $0 })
        }
        // Elkezdett, de még egyetlen részig sem megnézett sorozatok.
        return rest.filter { store.series.find($0.series)?.hidden != true }.map { Candidate(ids: $0.series, highest: nil, jellyfin: $0) } + known
    }

    private func loadBatch(replacing: Bool, _ note: String?) async {
        var found: [UpNext] = [], failed = false
        // Lezárt sorozatokból sok lehet, ezért egy körben legfeljebb hatvanat néz meg.
        var examined = 0
        while !queue.isEmpty, found.count < Self.batch, examined < 60 {
            let part = Array(queue.prefix(3))
            queue.removeFirst(part.count)
            examined += part.count
            let results = await withTaskGroup(of: (Int, Result<UpNext?, Error>).self) { group in
                for (i, c) in part.enumerated() {
                    group.addTask { do { return (i, .success(try await self.resolve(c))) } catch { return (i, .failure(error)) } }
                }
                var out: [(Int, Result<UpNext?, Error>)] = []
                for await r in group { out.append(r) }
                return out.sorted { $0.0 < $1.0 }.map(\.1)
            }
            guard !Task.isCancelled else { return }
            for r in results {
                switch r {
                case .success(let u): if let u { found.append(u) }
                case .failure: failed = true
                }
            }
        }
        upNext = (replacing ? [] : upNext) + found
        upNextHasMore = !queue.isEmpty
        upNextError = note ?? (failed ? "Néhány sorozat következő részét most nem sikerült lekérni." : nil)
        upNextLoading = false
        upNextLoaded = true
    }

    private func resolve(_ c: Candidate) async throws -> UpNext? {
        if let n = c.jellyfin {
            // Borító nélkül is hasznos, ezért a TMDB hibája itt nem számít.
            let film: TMDB.Film? = usesTMDB ? await { guard let id = try? await findTMDB(c.ids) else { return nil }; return try? await outside.series(id).film }() : nil
            return UpNext(ids: c.ids, episode: n.episode, name: n.name, film: film)
        }
        guard usesTMDB, let last = c.highest, let id = try await findTMDB(c.ids) else { return nil }
        do {
            let info = try await outside.series(id)
            if let aired = info.lastAired, aired <= last { return nil }
            let load = outside.episodes
            guard let e = try await NextEpisode.find(after: last, seasons: info.seasons, today: Day(outside.now()), load: { try await load(id, $0) }) else { return nil }
            return UpNext(ids: c.ids, episode: Episode(e.season, e.number), name: e.name, film: info.film)
        } catch TMDBError.missing { return nil }
    }
}
