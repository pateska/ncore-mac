import Foundation
import NCoreKit

/// Egy sorozat következő megnézendő része.
struct UpNext: Identifiable, Equatable {
    enum State: Equatable { case ready, started, coming(Day) }
    var state = State.ready
    var ids: MediaIDs
    var episode: Episode
    var name: String
    /// A TMDB adata; borítóhoz és a kereséshez kell, hiányozhat.
    var film: TMDB.Film?
    var id: String { "sorozat:\(ids.imdb ?? ids.tmdb.map(String.init) ?? ids.title)" }
    var title: String { film?.title ?? ids.title }
    var isOut: Bool { if case .coming = state { false } else { true } }
    var status: String {
        switch state {
        case .ready: episode.text
        case .started: "Itt tartasz: \(episode.code)"
        case .coming(let d): "\(episode.code) – \(d.long)"
        }
    }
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
        var series: @Sendable (Int, Bool) async throws -> TMDB.SeriesInfo = { try await Services.tmdb.series($0, fresh: $1) }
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
    @Published private(set) var skipped = 0
    @Published private(set) var syncing = false
    @Published private(set) var lastSync: Date?
    @Published private(set) var login: Login?
    @Published private(set) var loginError: String?

    @Published private(set) var upNext: [UpNext] = []
    /// Ahol mindent látott, de a következő rész dátuma már ismert.
    @Published private(set) var coming: [UpNext] = []
    /// Ahol mindent látott, és még nincs dátum.
    @Published private(set) var waiting: [String] = []
    /// Amit nem sikerült megállapítani, okonként a sorozatok címével.
    @Published private(set) var unresolved: [Unresolved: [String]] = [:]
    /// Minden sikeres frissítés után nő, mert a félbehagyott részek a megnézettek nélkül is változnak.
    @Published private(set) var syncs = 0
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
    /// A legutóbbi frissítés eredménye hibakereséshez; cím, név és kulcs nincs benne.
    static let resultKey = "jellyfinLastResult"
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
                let (events, skipped) = try await client.history(user: session.userID)
                let missing = store.missingItems(from: events)
                // Ha ez a kérés nem sikerül, a régi jelölések maradnak.
                let state = missing.isEmpty ? nil : try? await client.state(of: missing, user: session.userID)
                guard !Task.isCancelled else { return }
                var next = store
                try next.add(events, from: .jellyfin)
                if let state { try next.drop(unplayed: state.unplayed, played: state.played.union(events.compactMap(\.item))) }
                if next != store { store = next; revision += 1 }
                syncs += 1
                defaults.set("ok: \(events.filter { $0.episode == nil }.count) film, \(events.filter { $0.episode != nil }.count) rész, \(skipped) kihagyva", forKey: Self.resultKey)
                self.skipped = skipped
                syncError = nil
                lastSync = outside.now()
            } catch {
                guard !Task.isCancelled else { return }
                if error as? JellyfinError == .unauthorized { needsReconnect = true }
                syncError = error.localizedDescription
                defaults.set("hiba: \(Self.kind(error))", forKey: Self.resultKey)
            }
            syncing = false
        }
    }

    /// Az átirányítás címe nem kerül bele.
    private static func kind(_ e: Error) -> String {
        guard let e = e as? JellyfinError else { return "mentés" }
        if case .redirected = e { return "átirányítás" }
        return "\(e)"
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
        if hidden, error == nil { upNext.removeAll { $0.ids == ids }; coming.removeAll { $0.ids == ids } }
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

    enum Unresolved: Hashable, CaseIterable {
        case noKey, noID, noData
        func text(_ titles: [String]) -> String {
            switch self {
            case .noKey: "\(titles.count) sorozat következő részéhez TMDB-kulcs kell (Beállítások > TMDB): \(WatchCenter.list(titles))"
            case .noID: "A TMDB-n nem azonosítható, ezért nem tudom a következő részt: \(WatchCenter.list(titles))"
            case .noData: "A TMDB-n hiányzik a következő rész adata: \(WatchCenter.list(titles))"
            }
        }
    }

    nonisolated static func list(_ titles: [String]) -> String { titles.prefix(12).joined(separator: ", ") + (titles.count > 12 ? " és még \(titles.count - 12)" : "") }

    /// Magyarázat ahhoz, ami nem kapott csempét.
    var notes: [String] {
        (waiting.isEmpty ? [] : ["Naprakész vagy, a folytatás dátuma még nem ismert: \(Self.list(waiting))"])
            + Unresolved.allCases.compactMap { k in unresolved[k].map(k.text) }
    }

    private struct Candidate { var ids: MediaIDs; var highest: Episode?; var jellyfin: JellyfinClient.Next?; var started = false; var date: Date }
    private enum Outcome { case ready(UpNext), coming(UpNext), waiting(String), finished, unresolved(Unresolved, String) }

    var hidden: [WatchedSeries] { store.series.entries.filter(\.hidden).sorted { $0.ids.title < $1.ids.title } }
    /// Van-e miből folytatni.
    var hasSource: Bool { session != nil || store.series.entries.contains { $0.highest != nil } }

    /// Csak a lap megnyitásakor fut. A régi lista addig látszik, amíg az új el nem készül.
    func loadUpNext(fresh: Bool = false) {
        upNextTask?.cancel()
        upNextLoading = true
        upNextError = nil
        upNextTask = Task {
            var next: [JellyfinClient.Next] = [], started: [JellyfinClient.Next] = [], note: String?
            if let session, let token, !needsReconnect {
                do { (next, started) = try await client(session.address, token: token).progress(user: session.userID) } catch {
                    guard !Task.isCancelled else { return }
                    if error as? JellyfinError == .unauthorized { needsReconnect = true }
                    note = error.localizedDescription
                }
            }
            guard !Task.isCancelled else { return }
            queue = candidates(next, started)
            await loadBatch(replacing: true, fresh: fresh, note)
        }
    }

    func loadMoreUpNext() {
        guard !upNextLoading, upNextHasMore else { return }
        upNextLoading = true
        upNextTask = Task { await loadBatch(replacing: false, fresh: false, nil) }
    }

    /// Egy sorozat csak egyszer szerepel, a legutóbb nézett van elöl, a dátum nélküliek a végén.
    private func candidates(_ next: [JellyfinClient.Next], _ started: [JellyfinClient.Next]) -> [Candidate] {
        func entry(_ ids: MediaIDs) -> WatchedSeries? { store.series.find(ids) ?? (ids.hasID ? nil : store.series.find(title: ids.title)) }
        var all: [Candidate] = [], index: [String: Int] = [:]
        func key(_ ids: MediaIDs) -> String { ids.imdb ?? ids.tmdb.map { "tmdb\($0)" } ?? "\(ids.title)|\(ids.year ?? 0)" }
        for s in store.series.entries where s.highest != nil && !s.hidden {
            index[key(s.ids)] = all.count
            all.append(Candidate(ids: s.ids, highest: s.highest, date: s.latest))
        }
        for (n, isStarted) in started.map({ ($0, true) }) + next.map({ ($0, false) }) {
            let s = entry(n.series), ids = s?.ids ?? n.series
            guard s?.hidden != true, s?[n.episode]?.isSeen != true else { continue }
            guard let i = index[key(ids)] else {
                index[key(ids)] = all.count
                all.append(Candidate(ids: ids, jellyfin: n, started: isStarted, date: n.played ?? WatchMark.unknownDate))
                continue
            }
            guard all[i].jellyfin == nil else { continue }
            // Egy korábbi, kihagyott rész csak akkor számít, ha a Jellyfinben nézte utoljára a sorozatot.
            let isNewer = isStarted ? (n.played ?? WatchMark.unknownDate) >= (s?.latest ?? WatchMark.unknownDate) : s?.jellyfinIsNewest == true
            guard all[i].highest.map({ n.episode > $0 }) ?? true || isNewer else { continue }
            (all[i].jellyfin, all[i].started) = (n, isStarted)
            if isStarted, let d = n.played { all[i].date = max(all[i].date, d) }
        }
        return all.enumerated().sorted { ($1.element.date, $0.offset) < ($0.element.date, $1.offset) }.map(\.element)
    }

    private func loadBatch(replacing: Bool, fresh: Bool, _ note: String?) async {
        var ready: [UpNext] = [], later: [UpNext] = [], idle: [String] = [], open: [Unresolved: [String]] = [:], failed: [String] = []
        // Lezárt sorozatokból sok lehet, ezért egy körben legfeljebb hatvanat néz meg.
        var examined = 0
        while !queue.isEmpty, ready.count < Self.batch, examined < 60 {
            let part = Array(queue.prefix(3))
            queue.removeFirst(part.count)
            examined += part.count
            let results = await withTaskGroup(of: (Int, Result<Outcome, Error>).self) { group in
                for (i, c) in part.enumerated() {
                    group.addTask { do { return (i, .success(try await self.resolve(c, fresh: fresh))) } catch { return (i, .failure(error)) } }
                }
                var out: [(Int, Result<Outcome, Error>)] = []
                for await r in group { out.append(r) }
                return out.sorted { $0.0 < $1.0 }
            }
            guard !Task.isCancelled else { return }
            for (i, r) in results {
                switch r {
                case .success(.ready(let u)): ready.append(u)
                case .success(.coming(let u)): later.append(u)
                case .success(.waiting(let t)): idle.append(t)
                case .success(.finished): break
                case .success(.unresolved(let why, let t)): open[why, default: []].append(t)
                case .failure: failed.append(part[i].ids.title)
                }
            }
        }
        if replacing { (upNext, coming, waiting, unresolved) = ([], [], [], [:]) }
        upNext += ready
        coming = (coming + later).sorted { Self.day($0) < Self.day($1) }
        waiting += idle
        unresolved.merge(open) { $0 + $1 }
        upNextHasMore = !queue.isEmpty
        upNextError = note ?? (failed.isEmpty ? nil : "Ezek következő részét most nem sikerült lekérni: \(Self.list(failed))")
        upNextLoading = false
        upNextLoaded = true
    }

    private static func day(_ u: UpNext) -> Day { if case .coming(let d) = u.state { d } else { Day(0, 1, 1) } }

    private func resolve(_ c: Candidate, fresh: Bool) async throws -> Outcome {
        if let n = c.jellyfin {
            // Borító nélkül is hasznos, ezért a TMDB hibája itt nem számít.
            let film: TMDB.Film? = usesTMDB ? await { guard let id = try? await findTMDB(c.ids) else { return nil }; return try? await outside.series(id, false).film }() : nil
            return .ready(UpNext(state: c.started ? .started : .ready, ids: c.ids, episode: n.episode, name: n.name, film: film))
        }
        guard let last = c.highest else { return .finished }
        guard usesTMDB else { return .unresolved(.noKey, c.ids.title) }
        guard let id = try await findTMDB(c.ids) else { return .unresolved(.noID, c.ids.title) }
        let info: TMDB.SeriesInfo
        do { info = try await outside.series(id, fresh) } catch TMDBError.missing { return .unresolved(.noData, c.ids.title) }
        let load = outside.episodes
        func item(_ e: TMDB.EpisodeInfo, _ state: UpNext.State) -> UpNext { UpNext(state: state, ids: c.ids, episode: Episode(e.season, e.number), name: e.name, film: info.film) }
        switch try await NextEpisode.find(after: last, in: info, today: Day(outside.now()), load: { try await load(id, $0) }) {
        case .ready(let e): return .ready(item(e, .ready))
        case .coming(let e): return .coming(item(e, .coming(e.aired ?? Day(outside.now()))))
        case .waiting: return .waiting(info.film.title)
        case .finished: return .finished
        case .unknown: return .unresolved(.noData, info.film.title)
        }
    }
}
