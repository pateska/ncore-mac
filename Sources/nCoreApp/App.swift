import AppKit
import NCoreKit
import Network
import SwiftUI

@main
struct NCoreApp: App {
    @StateObject private var model = AppModel()
    @AppStorage(SettingsKey.textScale) private var textScale = 1.0
    @AppStorage(SettingsKey.gridScale) private var gridScale = 1.0
    @AppStorage(SettingsKey.gridMode) private var gridMode = false

    init() {
        Zoom.migrate()
        DetailPlace.migrate()
        Notifier.shared.activate()
    }

    /// Amit éppen látni: a rácsból megnyitott lap már a lista nagyítását követi.
    private var zoomsGrid: Bool { ((gridMode && !model.showsPage) || model.showsFilms) && model.popups.top == nil }
    private var zoom: Double {
        get { zoomsGrid ? gridScale : textScale }
        nonmutating set { if zoomsGrid { gridScale = newValue } else { textScale = newValue } }
    }

    var body: some Scene {
        Window("nCore", id: "main") {
            ContentView().environmentObject(model).frame(minWidth: 980, minHeight: 560)
        }
        .commands {
            CommandGroup(after: .toolbar) {
                Button("Frissítés") { model.refresh() }.keyboardShortcut("r")
                Toggle("Borítórács", isOn: $gridMode).keyboardShortcut("g")
                Divider()
                Button("Nagyítás") { zoom = Zoom.step(zoom, 1, grid: zoomsGrid) }.keyboardShortcut("+")
                    .disabled(zoom >= Zoom.range(grid: zoomsGrid).upperBound)
                Button("Kicsinyítés") { zoom = Zoom.step(zoom, -1, grid: zoomsGrid) }.keyboardShortcut("-")
                    .disabled(zoom <= Zoom.range(grid: zoomsGrid).lowerBound)
                Button("Eredeti méret") { zoom = 1 }.keyboardShortcut("0")
                Divider()
            }
            CommandGroup(after: .textEditing) {
                Button("Keresés") { model.searchFocus += 1 }.keyboardShortcut("f")
                    .disabled(model.needsLogin)
            }
            CommandGroup(replacing: .help) { HelpCommands(model: model) }
            CommandGroup(replacing: .appTermination) {
                Button("Kijelentkezés") { Task { await model.logout() } }
                Divider()
                Button("Kilépés az nCore-ból") { NSApp.terminate(nil) }.keyboardShortcut("q")
            }
        }
        Settings { SettingsView().environmentObject(model) }
    }
}

/// A mentés csak hibakereséshez kell, ezért az Option billentyűvel jelenik meg.
private struct HelpCommands: View {
    let model: AppModel

    var body: some View {
        let home = Link("nCore Mac a GitHubon", destination: URL(string: "https://github.com/pateska/ncore-mac")!)
        let save = Button("Oldalszerkezet mentése…") { Task { await model.saveStructure() } }
        if #available(macOS 15, *) {
            home.modifierKeyAlternate(.option) { save }
        } else {
            home
            save
        }
    }
}

@MainActor
final class AppModel: ObservableObject {
    struct DetailError {
        let message: String
        var missing = false
        var signedOut = false
    }

    /// Egy film további kiadásainak keresése; csak gombnyomásra vagy csempére kattintva indul.
    struct Releases {
        var items: [Torrent] = []
        var page = 0
        var hasMore = false
        var loading = false
        var error: DetailError?
        /// Hányadik keresésnél tart, ha az első nem hozott találatot.
        var step = 0
        /// Az utolsó oldalon nem volt megfelelő kiadás.
        var emptyPage = false
    }

    /// Mit mutat a főablak; a torrentlista a többi alatt is megmarad.
    enum Section { case torrents, favourites, upNext, popular, upcoming, discover, subtitles, account }

    struct Similar {
        var films: [TMDB.Film] = []
        var loading = false
        var error: String?
    }

    static let favouritesID = "kedvencek", upNextID = "folytatas", popularID = "nepszeru", upcomingID = "hamarosan", discoverID = "felfedezes", subtitlesID = "subdl", accountID = "fiok"

    /// Az elindított keresés; a keresőmező félkész tartalma nincs benne.
    @Published var query = Query()
    /// Az oldalsáv kijelölése.
    @Published var sidebar: String? = Category.all.id
    @Published private(set) var section = Section.torrents
    /// A torrentlista kategóriája, akkor is, ha épp a kedvencek látszanak.
    @Published private(set) var category = Category.all.id
    /// A Cmd+F növeli, erre a keresőmező megkapja a fókuszt.
    @Published var searchFocus = 0
    /// A Beállításokban szerkesztett kategóriák; azonnal mentődnek, de csak rövid szünet után lépnek életbe.
    @Published var categories = CategorySettings.load() {
        didSet {
            guard categories != oldValue else { return }
            categories.save()
            applyTask?.cancel()
            applyTask = Task {
                try? await Task.sleep(for: .seconds(1.5))
                if !Task.isCancelled { applyCategories() }
            }
        }
    }
    @Published private(set) var applied = CategorySettings.load()
    @Published var torrents: [Torrent] = []
    @Published var selection: Torrent.ID?
    @Published var loading = false
    @Published var error: String?
    @Published var needsLogin = false
    @Published var notice: String?
    /// A lista alatt lenyitott torrentek.
    @Published var expanded: Set<Torrent.ID> = []
    @Published private(set) var details: [Torrent.ID: TorrentDetails] = [:]
    @Published private(set) var detailErrors: [Torrent.ID: DetailError] = [:]
    /// A TMDB magyar leírása IMDb-azonosító szerint.
    @Published private(set) var overviews: [String: String] = [:]
    @Published private(set) var releases: [String: Releases] = [:]
    @Published private(set) var favourites = FavouritesStore(directory: Services.support)
    @Published private(set) var ratings = Ratings(file: Services.ratingsFile)
    /// A felugró ablak egymásból nyíló lapjai.
    @Published private(set) var popups = PopupStack()
    /// A rácsban oldalt vagy a borító alatt megnyitott lap.
    @Published private(set) var gridPage: ReleasePage?
    @Published private(set) var popular: [TMDB.Film] = []
    @Published private(set) var popularPage = 0
    @Published private(set) var popularHasMore = false
    @Published private(set) var popularLoading = false
    @Published private(set) var popularError: String?
    @Published private(set) var upcoming = UpcomingList(today: Day(Date()))
    @Published private(set) var upcomingLoading = false
    @Published private(set) var upcomingError: String?
    /// Az előzetes címe IMDb-azonosító szerint; csak a megnyitott részletekhez kéri le.
    @Published private(set) var trailers: [String: URL] = [:]
    /// A hasonló filmek IMDb-azonosító szerint, csak gombnyomásra.
    @Published private(set) var similar: [String: Similar] = [:]
    /// A TMDB-ről megnyitott filmek keresései.
    @Published private(set) var filmSearches: [String: [ReleaseSearch]] = [:]
    /// Kulcscserekor nő, hogy a borítók újra próbálkozzanak.
    @Published private(set) var tmdbRevision = 0
    @Published private(set) var hasTMDBKey = false
    @Published private(set) var page = 0
    @Published private(set) var hasMore = false
    /// Hány egymás utáni oldal nem hozott új csempét a rácsba.
    private(set) var pagesWithoutTile = 0

    /// A mentett filmek figyelése.
    private var watcher = FilmWatcher()
    private var watchTask: Task<Void, Never>?
    private var watchSleep: Task<Void, Never>?
    private var watchPause = Date.distantPast
    private var wakeObserver: NSObjectProtocol?
    private let network = NWPathMonitor()
    private var online = true
    private var filmToOpen: String?

    private var key: String?
    private var loadedQuery: Query?
    private var applyTask: Task<Void, Never>?
    private var popularTask: Task<Void, Never>?
    private var popularDate = Date.distantPast
    private var upcomingTask: Task<Void, Never>?
    private var upcomingDate = Date.distantPast
    /// Innen folytatja hiba után; sikertelen frissítésnél ez nem a látható lista.
    private var upcomingRetry: UpcomingList?
    private var task: Task<Void, Never>?
    private var detailTasks: [Torrent.ID: Task<Void, Never>] = [:]
    private var releaseTasks: [String: Task<Void, Never>] = [:]
    private var started = false
    private let client = NCoreClient.shared
    /// Külön figyelhető, hogy egy fordítás állapota ne rajzolja újra az egész ablakot.
    let subtitles = SubtitleCenter()
    let account = AccountCenter()
    let discover = DiscoverCenter()
    let watch = WatchCenter()
    private var activeObserver: NSObjectProtocol?
    private(set) lazy var finder = SubtitleFinder(center: subtitles)
    /// Belépés után és induláskor egyszer kell lekérni a fiók adatait.
    private var accountPending = true

    init() {
        query.types = applied.searchTypes(for: category)
        subtitles.notify = { [weak self] in self?.notice = $0 }
    }

    func start() async {
        // Az elrendezés váltásakor a nézet újra megjelenhet, ez ne indítson új keresést.
        guard !started else { return }
        started = true
        if let b = favourites.backup {
            notice = "A kedvencek fájlja sérült volt, a másolata: \(b.lastPathComponent)"
        }
        if let b = watch.store.backup { notice = "A megnézettek fájlja sérült volt, a másolata: \(b.lastPathComponent)" }
        activeObserver = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.watch.activate() }
        }
        Task {
            // A kulcskarika engedélyt kérhet, ezért nem a fő szálon olvassuk.
            let k = await Task.detached { Keychain.read(.tmdb) }.value
            await useTMDBKey(k)
            let s = await Task.detached { Keychain.read(.subdl) }.value
            // Közben a Beállításokban már megadhatták.
            if !subtitles.hasKey { await subtitles.useKey(s) }
            await watch.start()
        }
        Task {
            while true {
                if let fresh = await Task.detached(priority: .utility, operation: { await Services.updateRatings() }).value { ratings = fresh }
                try? await Task.sleep(for: .seconds(3600))
            }
        }
        await LoginSession.copyCookies()
        reload()
        startWatching()
    }

    /// Sikeres bejelentkezés után.
    func signedIn() {
        needsLogin = false
        accountPending = true
        watcher.reset()
        reload()
        wakeWatcher()
    }

    // MARK: Keresés

    /// A kedvencek között csak a részleteket kéri újra, a háttérben lévő keresést nem.
    func refresh() {
        switch section {
        case .torrents:
            accountPending = true
            reload()
        case .favourites: clearDetails()
        case .upNext: watch.sync(); watch.loadUpNext(fresh: true)
        case .popular: loadPopular(fresh: true)
        case .upcoming: loadUpcoming(fresh: true)
        case .discover: discover.refresh()
        case .subtitles: finder.submit()
        case .account: account.load(hitRuns: true)
        }
    }

    private func loadAccount() {
        guard accountPending else { return }
        accountPending = false
        account.load(hitRuns: section == .account || UserDefaults.standard.object(forKey: SettingsKey.showHitRun) as? Bool ?? true)
    }

    func select(_ id: String?) {
        switch id {
        case nil: return
        case Self.favouritesID: section = .favourites
        case Self.upNextID: section = .upNext
        case Self.popularID: section = .popular
        case Self.upcomingID: section = .upcoming
        case Self.discoverID: section = .discover
        case Self.subtitlesID: section = .subtitles
        case Self.accountID: section = .account
        case let id?:
            section = .torrents
            category = id
            query.types = applied.searchTypes(for: id)
        }
        closePopups()
        closeGridPage()
        sync()
    }

    /// Csak akkor keres, ha a torrentlista látszik, és a lekérdezés tényleg megváltozott.
    func sync() {
        if started, section == .torrents, query != loadedQuery { reload() }
    }

    func applyCategories() {
        applyTask?.cancel()
        guard applied != categories else { return }
        let visibility = applied.hidden != categories.hidden
        applied = categories
        guard visibility else { return }
        releaseTasks.values.forEach { $0.cancel() }
        releaseTasks = [:]
        releases = [:]
        if applied.searchTypes(for: category).isEmpty {
            if sidebar == category { sidebar = Category.all.id }
            category = Category.all.id
        }
        query.types = applied.searchTypes(for: category)
        sync()
    }

    /// A TMDB listái mindig rácsban látszanak.
    var showsFilms: Bool { section == .upNext || section == .popular || section == .upcoming || section == .discover }
    /// Saját elrendezésű lapok, a lista–rács váltó nem vonatkozik rájuk.
    var showsPage: Bool { section == .subtitles || section == .account }

    var allHidden: Bool { query.types.isEmpty }

    func reload() {
        task?.cancel()
        torrents = []
        selection = nil
        clearDetails()
        page = 0
        hasMore = false
        pagesWithoutTile = 0
        loadedQuery = query
        error = nil
        loading = false
        // Ha minden kategória rejtett, nincs mit keresni.
        if allHidden { loadAccount(); openWaitingFilm() } else { load() }
    }

    func loadMore(after t: Torrent) {
        if t.id == torrents.last?.id { loadMore() }
    }

    func loadMore() {
        if hasMore, !loading { load() }
    }

    private func load() {
        loading = true
        error = nil
        let query = query, next = page + 1
        task = Task {
            do {
                let result = try await client.search(query, page: next)
                guard !Task.isCancelled else { return }
                let known = Set(torrents.map(\.id))
                let fresh = result.torrents.filter { !known.contains($0.id) }
                let tiles = Grouping.tiles(torrents).count
                torrents += fresh
                pagesWithoutTile = Grouping.tiles(torrents).count > tiles ? 0 : pagesWithoutTile + 1
                hasMore = result.hasMore && !fresh.isEmpty
                key = result.key ?? key
                page = next
                needsLogin = false
                if next == 1 {
                    account.update(result.account)
                    loadAccount()
                }
            } catch {
                guard !Task.isCancelled else { return }
                if error as? NCoreError == .notLoggedIn { needsLogin = true; account.signedOut() } else { self.error = error.localizedDescription }
            }
            loading = false
            openWaitingFilm()
        }
    }

    func torrent(_ id: Torrent.ID?) -> Torrent? {
        guard let id else { return nil }
        return (section == .favourites ? favourites.torrents : torrents).first { $0.id == id }
    }

    // MARK: Részletek

    func toggle(_ id: Torrent.ID) {
        if expanded.remove(id) == nil { expanded.insert(id) }
    }

    /// A kérés a modellhez tartozik, így görgetéskor nem szakad meg és nem indul újra.
    func loadDetails(_ id: Torrent.ID) {
        guard details[id] == nil, detailTasks[id] == nil else { return }
        detailErrors[id] = nil
        detailTasks[id] = Task {
            do {
                let result = try await client.details(id: id)
                guard !Task.isCancelled else { return }
                details[id] = result
            } catch {
                guard !Task.isCancelled else { return }
                detailErrors[id] = failure(error)
            }
            detailTasks[id] = nil
        }
    }

    /// Megvárja a részleteket; a már betöltött vagy épp töltődő oldalt nem kéri le újra.
    func awaitDetails(_ id: Torrent.ID) async -> TorrentDetails? {
        loadDetails(id)
        await detailTasks[id]?.value
        return details[id]
    }

    func open(_ t: Torrent) { popups.open(.torrent(t)) }

    /// Borító alatt az ismételt kattintás becsukja.
    func open(_ page: ReleasePage, in place: DetailPlace = .popup) {
        switch place {
        case .popup: popups.open(.page(page))
        case .side: gridPage = page
        case .below: gridPage = gridPage?.id == page.id ? nil : page
        }
    }

    func stepPopup(to p: Popup) { popups.step(to: p) }
    func backFromPopup() { popups.back() }
    func closePopups() { if popups.top != nil { popups.close() } }
    func closeGridPage() { if gridPage != nil { gridPage = nil } }

    func login() {
        closePopups()
        needsLogin = true
    }

    private func failure(_ error: Error) -> DetailError {
        let e = error as? NCoreError
        return DetailError(message: error.localizedDescription, missing: e == .torrentMissing, signedOut: e == .notLoggedIn)
    }

    private func clearDetails() {
        detailTasks.values.forEach { $0.cancel() }
        releaseTasks.values.forEach { $0.cancel() }
        detailTasks = [:]
        releaseTasks = [:]
        details = [:]
        detailErrors = [:]
        releases = [:]
        expanded = []
        // A nyitott lap adatai is törlődtek.
        closePopups()
        closeGridPage()
    }

    func imdbID(_ t: Torrent) -> String? { t.imdbID ?? details[t.id]?.imdbID }

    /// Friss IMDb-pontszám, ennek hiányában az nCore által kiírt.
    func score(_ t: Torrent) -> Double? {
        guard t.isVideo else { return nil }
        return imdbID(t).flatMap { ratings?.score($0) } ?? t.siteScore
    }

    /// Magyar leírás a TMDB-ről; csak IMDb-azonosító alapján, sosem cím szerint.
    func loadOverview(_ t: Torrent) async {
        guard t.isVideo, hasTMDBKey, let id = imdbID(t), overviews[id] == nil else { return }
        if let text = try? await Services.tmdb.info(imdbID: id).overview { overviews[id] = text }
    }

    /// Az előzetest a leírás kikapcsolásakor is megkeresi; hiba esetén a gomb egyszerűen nem jelenik meg.
    func loadTrailer(_ t: Torrent) async {
        guard t.isVideo, hasTMDBKey, let id = imdbID(t), trailers[id] == nil else { return }
        if let url = try? await Services.tmdb.trailer(imdbID: id) { trailers[id] = url }
    }

    func useTMDBKey(_ k: String?) async {
        await Services.tmdb.setKey(k)
        hasTMDBKey = k != nil
        watch.useTMDB(k != nil)
        overviews = [:]
        similar = [:]
        popularTask?.cancel()
        popular = []
        popularPage = 0
        popularHasMore = false
        popularLoading = false
        popularError = nil
        trailers = [:]
        discover.reset()
        upcomingTask?.cancel()
        upcoming = UpcomingList(today: Day(Date()))
        upcomingLoading = false
        upcomingError = nil
        upcomingRetry = nil
        tmdbRevision += 1
        watcher.reset()
        wakeWatcher()
    }

    // MARK: TMDB-listák

    /// Megnyitáskor csak akkor tölt, ha még nincs lista, vagy már több órás.
    func showPopular() {
        if popular.isEmpty || Date().timeIntervalSince(popularDate) > 6 * 3600 { loadPopular(fresh: false) }
    }

    /// Az elejéről tölt; `fresh` esetén a tárolt válaszok helyett is újat kér.
    func loadPopular(fresh: Bool) {
        popularTask?.cancel()
        popularLoading = false
        popularPage = 0
        loadMorePopular(fresh: fresh)
    }

    func loadMorePopular(fresh: Bool = false) {
        guard hasTMDBKey, !popularLoading, popularPage == 0 || popularHasMore else { return }
        popularLoading = true
        popularError = nil
        let next = popularPage + 1
        popularTask = Task {
            do {
                let page = try await Services.tmdb.popular(page: next, fresh: fresh)
                guard !Task.isCancelled else { return }
                // Lapozás közben a sorrend változhat, ezért ugyanaz a film újra jöhet.
                let known = next == 1 ? [] : Set(popular.map(\.id))
                popular = (next == 1 ? [] : popular) + page.films.filter { !known.contains($0.id) }
                popularPage = next
                popularHasMore = next < min(page.pages, 500)
                if next == 1 { popularDate = Date() }
            } catch {
                guard !Task.isCancelled else { return }
                popularError = error.localizedDescription
            }
            popularLoading = false
        }
    }

    /// Éjfél után is újratölt, mert a tegnapi dátum már nem közelgő.
    func showUpcoming() {
        if upcoming.loaded == 0 || upcoming.today != Day(Date()) || Date().timeIntervalSince(upcomingDate) > 6 * 3600 { loadUpcoming(fresh: false) }
    }

    func loadUpcoming(fresh: Bool) {
        upcomingTask?.cancel()
        upcomingLoading = false
        loadMoreUpcoming(UpcomingList(today: Day(Date())), fresh: fresh)
    }

    func loadMoreUpcoming() { loadMoreUpcoming(upcomingRetry ?? upcoming, fresh: false) }

    private func loadMoreUpcoming(_ start: UpcomingList, fresh: Bool) {
        guard hasTMDBKey, !upcomingLoading, start.next != nil else { return }
        upcomingLoading = true
        upcomingError = nil
        upcomingRetry = nil
        upcomingTask = Task {
            var list = start
            do {
                // Az üres hónapokat átlépi, hogy a lista ne álljon meg náluk.
                let count = list.months.count
                while let days = list.next, list.months.count == count {
                    list.add(try await Services.tmdb.upcoming(days, today: list.today, fresh: fresh))
                    guard !Task.isCancelled else { return }
                    if list.loaded == 1 { upcomingDate = Date() }
                }
            } catch {
                guard !Task.isCancelled else { return }
                upcomingError = error.localizedDescription
                upcomingRetry = list
            }
            if list.loaded > 0 { upcoming = list }
            upcomingLoading = false
        }
    }

    /// Egy film leírása a saját lapjához. Az előzetes ugyanabból a tárolt válaszból jön, ha abban van.
    func filmOverview(_ film: TMDB.Film) async throws -> String? { try await Services.tmdb.details(of: film).overview }
    func filmTrailer(_ film: TMDB.Film) async -> URL? { try? await Services.tmdb.trailer(of: film) }

    func loadSimilar(_ imdbID: String) {
        guard hasTMDBKey, similar[imdbID]?.loading != true else { return }
        similar[imdbID] = Similar(loading: true)
        Task {
            var state = Similar()
            do { state.films = try await Services.tmdb.similar(imdbID: imdbID) } catch { state.error = error.localizedDescription }
            // Közben a kulcs törlése kiüríthette.
            if similar[imdbID] != nil { similar[imdbID] = state }
        }
    }

    /// Az nCore-on csak a film megnyitásakor keres: előbb lekéri az IMDb-azonosítót.
    func loadFilm(_ film: TMDB.Film, id: String) {
        guard releases[id] == nil else { return }
        releases[id] = Releases(loading: true)
        releaseTasks[id] = Task {
            var imdbID = favourites.film(film.id)?.imdbID
            if imdbID == nil { imdbID = try? await Services.tmdb.imdbID(of: film) }
            guard !Task.isCancelled else { return }
            let searches = ReleaseSearch.searches(for: film, imdbID: imdbID)
            filmSearches[id] = searches
            releases[id] = Releases()
            loadReleases(id, searches)
        }
    }

    /// Egy sorozat következő része: csak a részt vagy az egész évadot tartalmazó kiadások kellenek.
    func loadEpisode(_ u: UpNext, id: String) {
        guard releases[id] == nil else { return }
        releases[id] = Releases(loading: true)
        releaseTasks[id] = Task {
            var imdbID = u.ids.imdb
            if imdbID == nil, let film = u.film { imdbID = try? await Services.tmdb.imdbID(of: film) }
            guard !Task.isCancelled else { return }
            let searches = ReleaseSearch.searches(for: u.searchFilm, imdbID: imdbID, episode: u.episode)
            filmSearches[id] = searches
            releases[id] = Releases()
            loadReleases(id, searches)
        }
    }

    // MARK: További kiadások

    /// A keresések közül az elsőt használja, amelyik első oldalán van megfelelő kiadás.
    func loadReleases(_ id: String, _ searches: [ReleaseSearch]) {
        let searches = searches.map { $0.limited(to: applied) }
        var state = releases[id] ?? Releases()
        guard let first = searches.first, !state.loading, state.page == 0 || state.hasMore else { return }
        guard !first.query.types.isEmpty else {
            state.error = DetailError(message: "Minden film- és sorozatkategória el van rejtve a Beállításokban.")
            releases[id] = state
            return
        }
        state.loading = true
        state.error = nil
        releases[id] = state
        releaseTasks[id] = Task {
            var state = state, next = state.page + 1
            do {
                while true {
                    let search = searches[min(state.step, searches.count - 1)]
                    let result = try await client.search(search.query, page: next)
                    guard !Task.isCancelled else { return }
                    key = result.key ?? key
                    let known = Set(state.items.map(\.id))
                    let fresh = result.torrents.filter { !known.contains($0.id) && search.matches($0) }
                    // Amit a felhasználó így meglátott, arról már nem kell értesítést kapnia.
                    if id.hasPrefix("film:"), fresh.contains(where: search.confirms) { markSeen(String(id.dropFirst(5))) }
                    if next == 1, fresh.isEmpty, state.step + 1 < searches.count { state.step += 1; continue }
                    state.items += fresh
                    state.emptyPage = fresh.isEmpty
                    state.hasMore = result.hasMore
                    state.page = next
                    break
                }
            } catch {
                guard !Task.isCancelled else { return }
                state.error = failure(error)
            }
            state.loading = false
            releases[id] = state
        }
    }

    // MARK: Műveletek

    func toggleFavourite(_ t: Torrent) {
        do {
            try favourites.toggle(t)
        } catch {
            notice = "Nem sikerült menteni: \(error.localizedDescription)"
        }
    }

    // MARK: Mentett filmek

    func toggleFavourite(_ film: TMDB.Film) {
        do {
            try favourites.toggle(film)
        } catch {
            notice = "Nem sikerült menteni: \(error.localizedDescription)"
            return
        }
        guard favourites.film(film.id) != nil else { return }
        Task {
            // Ha most nem sikerül, az ellenőrzés később újra lekéri.
            if let id = try? await Services.tmdb.imdbID(of: film) { try? favourites.setIMDbID(id, for: film.id) }
            wakeWatcher()
        }
        if watching { Task { await Notifier.shared.askIfNeeded() } }
    }

    private func markSeen(_ film: String) {
        if let f = favourites.film(film), f.status != .available { try? favourites.markSeen(film, at: Date()) }
    }

    private var watching: Bool { UserDefaults.standard.object(forKey: SettingsKey.watchFilms) as? Bool ?? true }

    func watchChanged() {
        wakeWatcher()
        if watching, !favourites.films.isEmpty { Task { await Notifier.shared.askIfNeeded() } }
    }

    private func startWatching() {
        guard watchTask == nil else { return }
        // Induláskor a lista betöltése az első.
        watchPause = Date().addingTimeInterval(20)
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                // Ébredés után a hálózat csak később áll helyre.
                self?.watchPause = Date().addingTimeInterval(30)
                self?.wakeWatcher()
            }
        }
        network.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor in
                self?.online = online
                if online { self?.wakeWatcher() }
            }
        }
        network.start(queue: .global(qos: .utility))
        watchTask = Task { await watch() }
    }

    /// Csak a várakozást szakítja meg, a futó ellenőrzést és a kérések közti szünetet nem.
    private func wakeWatcher() { watchSleep?.cancel() }

    private func watch() async {
        while !Task.isCancelled {
            var until = Date().addingTimeInterval(600)
            if !online || needsLogin {
                // Ezek megszűnésekor wakeWatcher() szól.
            } else if watchPause > Date() {
                until = watchPause
            } else if let film = watcher.due(favourites.films, watching: watching, now: Date()) {
                await check(film)
                watchPause = Date().addingTimeInterval(.random(in: 6...12))
                until = watchPause
            } else if let next = watcher.next(favourites.films, watching: watching, now: Date()) {
                until = min(until, next)
            }
            let seconds = max(until.timeIntervalSinceNow, 1)
            let sleep = Task { _ = try? await Task.sleep(for: .seconds(seconds)) }
            watchSleep = sleep
            await sleep.value
        }
    }

    /// Háttérben fut: hibánál csak később próbálja újra, bejelentkező ablakot sosem nyit.
    private func check(_ film: SavedFilm) async {
        do {
            let result = try await FilmCheck.run(film, settings: applied) {
                try await Services.tmdb.imdbID(of: $0)
            } search: {
                try await client.search($0, page: 1).torrents
            } pause: {
                try await Task.sleep(for: .seconds(.random(in: 4...8)))
            }
            watcher.succeeded()
            guard let result else { watcher.postpone(film.id, now: Date()); return }
            // Közben törölhették a kedvencekből; ilyenkor nincs mit feljegyezni.
            let notify = try favourites.record(film.id, result, at: Date())
            guard result.found else { return }
            let page = "film:\(film.id)"
            if !(popups.items.compactMap(\.page) + [gridPage].compactMap { $0 }).contains(where: { $0.releasesID == page }) { releases[page] = nil }
            if notify, watching {
                Notifier.shared.post(id: film.id, title: film.film.title + (film.film.year.map { " (\($0))" } ?? ""))
            }
        } catch {
            watcher.failed(now: Date())
        }
    }

    /// Értesítésre kattintáskor. Induláskor megvárja az első betöltést, kijelentkezve a bejelentkezést.
    func openFromNotification(_ film: String) {
        filmToOpen = film
        NSApp.activate()
        NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }?.makeKeyAndOrderFront(nil)
        openWaitingFilm()
    }

    private func openWaitingFilm() {
        guard let id = filmToOpen, started, loadedQuery != nil, !loading, !needsLogin else { return }
        filmToOpen = nil
        guard let film = favourites.film(id)?.film else { return }
        let page = ReleasePage(source: .film(film))
        guard popups.top?.id != page.id else { return }
        // A korábbi, még üres találat ne maradjon ott.
        releases[page.id] = nil
        popups.close()
        open(page)
    }

    func nfo(_ id: Torrent.ID) async throws -> String { try await client.nfo(id: id) }

    func download(_ t: Torrent) {
        Task {
            do {
                let data = try await client.torrentFile(id: t.id, key: key)
                notice = try await QBittorrent.open(data, name: t.title, id: t.id)
            } catch {
                notice = "Nem sikerült: \(error.localizedDescription)"
            }
        }
    }

    /// Ha a fiókkártya üres marad: a lapok váza, amiből a szöveg, a szám és a hivatkozás is hiányzik.
    func saveStructure() async {
        notice = "Az oldalak vázának összeállítása…"
        do {
            let text = try await client.structure(names: [account.account.name].compactMap { $0 })
            let panel = NSSavePanel()
            panel.nameFieldStringValue = "ncore-oldalszerkezet.txt"
            panel.message = "Csak az oldal vázát tartalmazza, nevet, számot és kulcsot nem. Mielőtt elküldöd valakinek, nézd át."
            guard panel.runModal() == .OK, let url = panel.url else { notice = nil; return }
            try Data(text.utf8).write(to: url)
            notice = "Mentve: \(url.lastPathComponent)"
        } catch { notice = error.localizedDescription }
    }

    func logout() async {
        await LoginSession.clear()
        task?.cancel()
        torrents = []
        selection = nil
        clearDetails()
        key = nil
        loading = false
        hasMore = false
        account.signedOut()
        needsLogin = true
    }
}

enum QBittorrent {
    @MainActor
    static func open(_ data: Data, name: String, id: String) async throws -> String {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nCore", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safe = name.components(separatedBy: CharacterSet(charactersIn: "/\\:\0\n")).joined(separator: "_").prefix(80)
        let file = dir.appendingPathComponent("\(id) \(safe).torrent")
        try data.write(to: file, options: .atomic)
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "org.qbittorrent.qBittorrent") else {
            NSWorkspace.shared.activateFileViewerSelecting([file])
            return "A qBittorrent nem található ezen a Macen, a torrent fájlt a Finderben mutatom."
        }
        _ = try await NSWorkspace.shared.open([file], withApplicationAt: app, configuration: .init())
        return "Átadva a qBittorrentnek: \(name)"
    }
}
