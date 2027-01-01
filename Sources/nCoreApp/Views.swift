import NCoreKit
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    /// A torrentkeresés félkész tartalma; Enterig nincs hatása.
    @State private var draft = SearchDraft()
    @State private var favouritesText = ""
    @State private var popularText = ""
    @State private var hitRunText = ""
    /// Az eszköztár nem zsugorítja a mezőt, hanem elrejti, ezért az ablakhoz igazodik.
    @State private var searchWidth: CGFloat = 300
    @AppStorage(SettingsKey.listDetails) private var listDetails = DetailPlace.below
    @AppStorage(SettingsKey.gridDetails) private var gridDetails = DetailPlace.popup
    @AppStorage(SettingsKey.gridMode) private var gridMode = false
    @AppStorage(SettingsKey.textScale) private var textScale = 1.0

    var body: some View {
        splitView
        .environment(\.gridTarget, model.gridPage?.itemID)
        .accessibilityHidden(model.popups.top != nil)
        .overlay { if let top = model.popups.top { PopupOverlay(popup: top, source: popupSource) } }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { searchWidth = min(max($0 - 680, 300), 400) }
        .onChange(of: model.sidebar) { _, new in model.select(new) }
        .onChange(of: model.query) { model.sync() }
        // A helyben szűrő keresés eredménye a felugró ablak alatt nem látszana.
        .onChange(of: favouritesText) { model.closePopups() }
        .onReceive(model.discover.$text.dropFirst().removeDuplicates()) { _ in model.closePopups() }
        .onChange(of: gridDetails) { model.closeGridPage() }
        .toolbar {
            ToolbarItemGroup {
                Picker("Nézet", selection: $gridMode) {
                    Label("Lista", systemImage: "list.bullet").tag(false)
                    Label("Borítórács", systemImage: "square.grid.2x2").tag(true)
                }
                .pickerStyle(.segmented).disabled(model.showsFilms || model.showsPage)
                ZoomSlider(grid: showsGrid && model.popups.top == nil)
                Menu {
                    Picker("Rendezés", selection: $model.query.sort) {
                        ForEach(SortField.allCases, id: \.self) { Text($0.label).tag($0) }
                    }.pickerStyle(.inline)
                    Picker("Irány", selection: $model.query.descending) {
                        Text("Csökkenő").tag(true)
                        Text("Növekvő").tag(false)
                    }.pickerStyle(.inline)
                } label: { Label("Rendezés", systemImage: "line.3.horizontal.decrease.circle") }
                .disabled(model.section != .torrents)
                Button { model.refresh() } label: { Label("Frissítés", systemImage: "arrow.clockwise") }
            }
            // A mezőnek saját kerete van, az új rendszerek közös gombháttere nem kell köré.
            if #available(macOS 26, *) {
                ToolbarItem { searchBox }.sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem { searchBox }
            }
        }
        .modifier(NoticeOverlay())
        .sheet(isPresented: $model.needsLogin) {
            LoginView { model.signedIn() }
        }
        .environment(\.rowScale, textScale)
        .task { await model.start() }
        // Az induláskor érkezett kattintást is megkapja, mert az első értéket is figyeli.
        .onReceive(Notifier.shared.$clicked.compactMap { $0 }) { id in
            Notifier.shared.clicked = nil
            model.openFromNotification(id)
        }
    }

    private var showsGrid: Bool { (gridMode && !model.showsPage) || model.showsFilms }

    @ViewBuilder private var searchBox: some View {
        switch model.section {
        case .torrents:
            SearchBox(text: Binding { draft.text } set: { new in
                // A mező kiürítése ugyanazt teszi, mint a törlés gomb.
                if new.isEmpty, !draft.text.isEmpty { draft.clear(&model.query) } else { draft.text = new }
            }, field: $draft.field, prompt: Category.searchPrompt(for: model.category), width: searchWidth, focus: model.searchFocus) {
                draft.submit(to: &model.query)
            } clear: { draft.clear(&model.query) }
        case .favourites:
            SearchBox(text: $favouritesText, prompt: "Keresés a kedvencek között", width: searchWidth, focus: model.searchFocus) {} clear: { favouritesText = "" }
        case .popular, .upcoming, .upNext:
            // A TMDB-listákban nincs mit szűrni: innen az nCore egészében keres.
            SearchBox(text: $popularText, field: $draft.field, prompt: Category.searchPrompt(for: Category.all.id), width: searchWidth, focus: model.searchFocus) {
                guard !popularText.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                draft.text = popularText
                popularText = ""
                draft.submit(to: &model.query)
                model.sidebar = Category.all.id
            } clear: { popularText = "" }
        case .discover: DiscoverSearchBox(center: model.discover, width: searchWidth, focus: model.searchFocus)
        case .subtitles: SubtitleSearchBox(finder: model.finder, width: searchWidth, focus: model.searchFocus)
        case .account:
            SearchBox(text: $hitRunText, prompt: "Keresés a seedelésre várók között", width: searchWidth, focus: model.searchFocus) {} clear: { hitRunText = "" }
        }
    }

    @ViewBuilder private var splitView: some View {
        if model.showsPage || (showsGrid ? gridDetails : listDetails) != .side {
            NavigationSplitView { sidebar } detail: { sectionView }
        } else {
            NavigationSplitView {
                sidebar
            } content: {
                sectionView.navigationSplitViewColumnWidth(min: 400, ideal: 520)
            } detail: {
                sideDetail.navigationSplitViewColumnWidth(min: 320, ideal: 440)
            }
        }
    }

    @ViewBuilder private var sideDetail: some View {
        if showsGrid {
            if let page = model.gridPage {
                ReleasePageView(page: page, place: .side) { ZoomSlider(grid: false) }.id(page.id)
            } else {
                ContentUnavailableView("Válassz egy borítót", systemImage: "film")
            }
        } else if let t = model.torrent(model.selection) {
            DetailView(torrent: t).id(t.id)
        } else {
            ContentUnavailableView("Válassz egy torrentet", systemImage: "film")
        }
    }

    @ViewBuilder private var sectionView: some View {
        switch model.section {
        case .upNext: UpNextView(center: model.watch)
        case .popular: PopularView()
        case .upcoming: UpcomingView()
        case .discover: DiscoverView(center: model.discover)
        case .subtitles: SubtitleFinderView(finder: model.finder, center: model.subtitles)
        case .account: HitRunView(center: model.account, filter: hitRunText)
        default: TorrentList(place: listDetails, grid: gridMode, filter: favouritesText)
        }
    }

    /// A látható lista sorrendje, amin a felugró ablak nyilai végigmennek.
    private var popupOrder: [Popup] {
        func items(_ torrents: [Torrent]) -> [Popup] {
            if gridMode { return gridDetails == .popup ? Grouping.tiles(torrents).map { .page(.init(source: .tile($0))) } : [] }
            return listDetails == .popup ? torrents.map { .torrent($0) } : []
        }
        switch model.section {
        case .torrents: return items(model.torrents)
        case .favourites:
            let filter = FavouriteFilter(favouritesText)
            return model.favourites.films.filter(filter.matches).map { .page(.init(source: .film($0.film))) } + items(model.favourites.torrents.filter(filter.matches))
        case .upNext: return (model.watch.upNext + model.watch.coming).map { .page(.init(source: .episode($0))) }
        case .popular: return model.popular.map { .page(.init(source: .film($0))) }
        case .upcoming: return model.upcoming.months.flatMap(\.films).map { .page(.init(source: .upcoming($0))) }
        case .discover: return model.discover.films.map { .page(.init(source: .film($0))) }
        case .subtitles, .account: return []
        }
    }

    private var popupSource: PopupPager.Source {
        let model = model
        return .init(order: { popupOrder }, current: { model.popups.top }, hasMore: {
            switch model.section {
            case .torrents: model.hasMore
            case .upNext: model.watch.upNextHasMore
            case .popular: model.popularHasMore
            case .upcoming: model.upcoming.next != nil
            case .discover: model.discover.hasMore
            case .favourites, .subtitles, .account: false
            }
        }, loading: {
            switch model.section {
            case .torrents: model.loading
            case .upNext: model.watch.upNextLoading
            case .popular: model.popularLoading
            case .upcoming: model.upcomingLoading
            case .discover: model.discover.loading
            case .favourites, .subtitles, .account: false
            }
        }, failed: {
            switch model.section {
            case .torrents: model.error != nil
            case .upNext: model.watch.upNextError != nil
            case .popular: model.popularError != nil
            case .upcoming: model.upcomingError != nil
            case .discover: model.discover.error != nil
            case .favourites, .subtitles, .account: false
            }
        }, load: {
            switch model.section {
            case .torrents: model.loadMore()
            case .upNext: model.watch.loadMoreUpNext()
            case .popular: model.loadMorePopular()
            case .upcoming: model.loadMoreUpcoming()
            case .discover: model.discover.loadMore()
            case .favourites, .subtitles, .account: break
            }
        }, show: { model.stepPopup(to: $0) })
    }

    private var sidebar: some View {
        Sidebar().navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 270)
    }
}

struct NoticeOverlay: ViewModifier {
    @EnvironmentObject private var model: AppModel

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if let notice = model.notice {
                Text(notice).padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.regularMaterial, in: Capsule()).padding()
                    .task(id: notice) {
                        try? await Task.sleep(for: .seconds(4))
                        if !Task.isCancelled { model.notice = nil }
                    }
            }
        }
    }
}

/// A kedvencek helyi szűrése: minden beírt szónak szerepelnie kell.
struct FavouriteFilter {
    let words: [Substring]
    init(_ text: String) { words = text.split(separator: " ") }
    func matches(_ t: Torrent) -> Bool { words.allSatisfy { "\(t.title) \(t.altTitle)".localizedStandardContains($0) } }
    func matches(_ f: SavedFilm) -> Bool { words.allSatisfy { "\(f.film.title) \(f.film.originalTitle)".localizedStandardContains($0) } }
}

struct TorrentList: View {
    @EnvironmentObject private var model: AppModel
    /// Hol nyílnak a részletek a listában.
    let place: DetailPlace
    let grid: Bool
    /// A keresőmező szövege; csak a kedvenceket szűri helyben.
    let filter: String

    var body: some View {
        rows.overlay {
            if model.section == .favourites {
                if model.favourites.torrents.isEmpty, model.favourites.films.isEmpty {
                    ContentUnavailableView("Még nincs kedvenced", systemImage: "star",
                                           description: Text("A torrentek és a filmek csillagával adhatsz hozzá."))
                } else if torrents.isEmpty, films.isEmpty {
                    ContentUnavailableView.search(text: filter)
                }
            } else if model.allHidden {
                ContentUnavailableView {
                    Label("Minden kategória el van rejtve", systemImage: "eye.slash")
                } description: { Text("Kapcsolj be legalább egy kategóriát a Beállításokban, hogy legyen miben keresni.") } actions: {
                    SettingsLink { Text("Beállítások megnyitása") }
                }
            } else if let error = model.error {
                ContentUnavailableView {
                    Label("Hiba", systemImage: "exclamationmark.triangle")
                } description: { Text(error) } actions: { Button("Újra") { model.reload() } }
            } else if model.torrents.isEmpty && !model.loading && !model.needsLogin {
                ContentUnavailableView("Nincs találat", systemImage: "magnifyingglass")
            }
        }
    }

    private var torrents: [Torrent] {
        guard model.section == .favourites else { return model.torrents }
        return model.favourites.torrents.filter(FavouriteFilter(filter).matches)
    }

    private var films: [SavedFilm] { model.favourites.films.filter(FavouriteFilter(filter).matches) }

    /// A kedvenceknél két szakasz van; ha mindkettő üres, a felirat kerül a helyükre.
    private var sectioned: Bool { model.section == .favourites && !(torrents.isEmpty && films.isEmpty) }

    private func heading(_ title: String, _ isEmpty: Bool, _ help: String) -> some View {
        SectionHeading(title: title, note: !isEmpty ? nil : filter.isEmpty ? help : "Nincs találat.", grid: grid)
    }

    private var filmHeading: some View {
        heading("Filmek", films.isEmpty, "Még nincs mentett filmed. A népszerű, a közelgő és a hasonló filmek borítóján lévő csillaggal adhatsz hozzá.")
    }

    private var torrentHeading: some View {
        heading("Torrentek", torrents.isEmpty, "Még nincs mentett torrented. A torrentek melletti csillaggal adhatsz hozzá.")
    }

    @ViewBuilder private var rows: some View {
        if grid, sectioned {
            let films = films, tiles = Grouping.tiles(torrents)
            CoverGrid { width in
                GridSection(items: films, header: filmHeading) { FilmTile(film: $0.film, width: width, scale: coverTextScale(width), status: $0.status) }
                GridSection(items: tiles, header: torrentHeading) { TileView(tile: $0, width: width) }
            } footer: {}
        } else if grid {
            TileGrid(torrents: torrents, paged: model.section == .torrents)
        } else if place != .side {
            ScrollView {
                LazyVStack(spacing: 0) {
                    if sectioned {
                        filmHeading.padding(.horizontal, 14)
                        ForEach(films) { f in
                            FilmRow(saved: f).padding(.leading, place == .popup ? 14 : 36).padding(.trailing, 14).padding(.vertical, 8)
                            Divider()
                        }
                        torrentHeading.padding(.horizontal, 14)
                    }
                    ForEach(torrents) { t in
                        InlineTorrentRow(torrent: t, popup: place == .popup).onAppear { more(t) }
                    }
                    spinner
                }
            }
        } else {
            List(selection: $model.selection) {
                if sectioned {
                    filmHeading.selectionDisabled()
                    ForEach(films) { FilmRow(saved: $0).padding(.vertical, 4).selectionDisabled() }
                    torrentHeading.selectionDisabled()
                }
                ForEach(torrents) { t in
                    HStack(spacing: 12) {
                        RowCover(torrent: t)
                        TorrentText(torrent: t)
                        TorrentButtons(torrent: t)
                    }
                    .padding(.vertical, 4)
                    .onAppear { more(t) }
                    .contextMenu { TorrentMenu(torrent: t) }
                }
                spinner
            }
        }
    }

    private func more(_ t: Torrent) {
        if model.section == .torrents { model.loadMore(after: t) }
    }

    @ViewBuilder private var spinner: some View {
        if model.loading, model.section == .torrents { ProgressView().frame(maxWidth: .infinity).padding() }
    }
}

/// Szakaszcím a kedvencekben és a hónapok fölött; üres szakasznál alatta rövid magyarázat.
struct SectionHeading: View {
    @AppStorage(SettingsKey.gridScale) private var gridScale = 1.0
    @Environment(\.rowScale) private var rowScale
    let title: String
    let note: String?
    let grid: Bool

    var body: some View {
        let scale = grid ? coverTextScale(170 * gridScale) : rowScale
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 15 * scale, weight: .bold)).accessibilityAddTraits(.isHeader)
            if let note { Text(note).font(.system(size: 12 * scale)).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 14).padding(.bottom, 6)
    }
}
