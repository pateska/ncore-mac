import NCoreKit
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    /// A torrentkeresés félkész tartalma; Enterig nincs hatása.
    @State private var draft = SearchDraft()
    @State private var favouritesText = ""
    @State private var popularText = ""
    /// Az eszköztár nem zsugorítja a mezőt, hanem elrejti, ezért az ablakhoz igazodik.
    @State private var searchWidth: CGFloat = 300
    @AppStorage(SettingsKey.inlineDetails) private var inlineDetails = true
    @AppStorage(SettingsKey.gridMode) private var gridMode = false
    @AppStorage(SettingsKey.textScale) private var textScale = 1.0

    var body: some View {
        splitView
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { searchWidth = min(max($0 - 680, 300), 400) }
        .onChange(of: model.sidebar) { _, new in model.select(new) }
        .onChange(of: model.query) { model.sync() }
        .toolbar {
            ToolbarItemGroup {
                Picker("Nézet", selection: $gridMode) {
                    Label("Lista", systemImage: "list.bullet").tag(false)
                    Label("Borítórács", systemImage: "square.grid.2x2").tag(true)
                }
                .pickerStyle(.segmented).disabled(model.showsFilms)
                ZoomSlider(grid: showsGrid && model.openPage == nil)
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
        .sheet(item: $model.openPage) { ReleaseSheet(page: $0).id($0.id).environment(\.rowScale, textScale) }
        .environment(\.rowScale, textScale)
        .task { await model.start() }
        // Az induláskor érkezett kattintást is megkapja, mert az első értéket is figyeli.
        .onReceive(Notifier.shared.$clicked.compactMap { $0 }) { id in
            Notifier.shared.clicked = nil
            model.openFromNotification(id)
        }
    }

    private var showsGrid: Bool { gridMode || model.showsFilms }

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
        case .popular, .upcoming:
            // A TMDB-listákban nincs mit szűrni: innen az nCore egészében keres.
            SearchBox(text: $popularText, field: $draft.field, prompt: Category.searchPrompt(for: Category.all.id), width: searchWidth, focus: model.searchFocus) {
                guard !popularText.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                draft.text = popularText
                popularText = ""
                draft.submit(to: &model.query)
                model.sidebar = Category.all.id
            } clear: { popularText = "" }
        }
    }

    @ViewBuilder private var splitView: some View {
        // A rács mellett nincs részletek oszlop, ott a csempe külön lapon nyílik.
        if inlineDetails || showsGrid {
            NavigationSplitView { sidebar } detail: {
                switch model.section {
                case .popular: PopularView()
                case .upcoming: UpcomingView()
                default: TorrentList(inline: true, grid: gridMode, filter: favouritesText)
                }
            }
        } else {
            NavigationSplitView {
                sidebar
            } content: {
                TorrentList(inline: false, grid: false, filter: favouritesText).navigationSplitViewColumnWidth(min: 420, ideal: 560)
            } detail: {
                if let t = model.torrent(model.selection) {
                    DetailView(torrent: t).id(t.id)
                } else {
                    ContentUnavailableView("Válassz egy torrentet", systemImage: "film")
                }
            }
        }
    }

    private var sidebar: some View {
        // A gomb a lista alatt van, nem benne, ezért nem gördül el.
        VStack(spacing: 0) {
            List(selection: $model.sidebar) {
                Section("Kategóriák") {
                    Text(Category.all.name).tag(Category.all.id)
                    ForEach(model.applied.visibleGroups, id: \.group.id) { item in
                        DisclosureGroup {
                            ForEach(item.children) { Text($0.name).tag($0.id) }
                        } label: {
                            Text(item.group.name).tag(item.group.id)
                        }
                    }
                }
                Section("Gyűjtemények") {
                    Label("Kedvencek", systemImage: "star").tag(AppModel.favouritesID)
                    Label("Népszerű most", systemImage: "flame").tag(AppModel.popularID)
                    Label("Hamarosan", systemImage: "calendar").tag(AppModel.upcomingID)
                }
            }
            .listStyle(.sidebar)
            Divider()
            SettingsLink {
                Label("Beállítások", systemImage: "gearshape").frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.vertical, 10).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .navigationSplitViewColumnWidth(min: 150, ideal: 180, max: 220)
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

struct TorrentList: View {
    @EnvironmentObject private var model: AppModel
    let inline: Bool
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
        let words = filter.split(separator: " ")
        return model.favourites.torrents.filter { t in
            words.allSatisfy { "\(t.title) \(t.altTitle)".localizedStandardContains($0) }
        }
    }

    private var films: [SavedFilm] {
        let words = filter.split(separator: " ")
        return model.favourites.films.filter { f in
            words.allSatisfy { "\(f.film.title) \(f.film.originalTitle)".localizedStandardContains($0) }
        }
    }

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
                Section {
                    ForEach(films) { FilmTile(film: $0.film, width: width, scale: coverTextScale(width), status: $0.status) }
                } header: { filmHeading }
                Section { ForEach(tiles) { TileView(tile: $0, width: width) } } header: { torrentHeading }
            } footer: {}
        } else if grid {
            TileGrid(torrents: torrents, paged: model.section == .torrents)
        } else if inline {
            ScrollView {
                LazyVStack(spacing: 0) {
                    if sectioned {
                        filmHeading.padding(.horizontal, 14)
                        ForEach(films) { f in
                            FilmRow(saved: f).padding(.leading, 36).padding(.trailing, 14).padding(.vertical, 8)
                            Divider()
                        }
                        torrentHeading.padding(.horizontal, 14)
                    }
                    ForEach(torrents) { t in
                        InlineTorrentRow(torrent: t).onAppear { more(t) }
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
