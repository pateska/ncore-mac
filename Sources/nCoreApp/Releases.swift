import NCoreKit
import SwiftUI

/// Egy kiadás sora: teljes név, jelvények, adatok és gombok.
private struct ReleaseRow: View {
    @Environment(\.rowScale) private var scale
    let torrent: Torrent
    var isOpen: Bool?
    var toggle: () -> Void = {}

    var body: some View {
        HStack(spacing: 10) {
            if let isOpen {
                Button(action: toggle) {
                    HStack(spacing: 10) {
                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(isOpen ? 90 : 0))
                        text
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityValue(isOpen ? "Lenyitva" : "Összecsukva")
            } else {
                text
            }
            TorrentButtons(torrent: torrent)
        }
        .padding(.vertical, 8).contextMenu { TorrentMenu(torrent: torrent) }
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 4 * scale) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                ReleaseName(torrent: torrent)
                // Filmnél a lap fejléce már mutatja.
                if torrent.isSeries { SeenMark(subject: .torrents([torrent])).font(.system(size: 12 * scale)) }
            }
            if !torrent.badges.isEmpty { BadgeRow(badges: torrent.badges) }
            TorrentMeta(torrent: torrent, showScore: false)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A megtalált kiadások, lapozással. Keresést csak a hívó vagy a „Több” gomb indít.
struct ReleaseList: View {
    @EnvironmentObject private var model: AppModel
    let id: String
    let searches: [ReleaseSearch]
    /// Már ismert kiadások, ezek a keresés előtt is látszanak.
    var known: [Torrent] = []
    var excluding: Torrent.ID?
    var showsDetails = false
    var shown: TileInfo.Description?
    /// Ezt írja ki, ha egyetlen kiadás sincs.
    var emptyText = "Nincs másik kiadás."
    @State private var open: Set<Torrent.ID> = []

    var body: some View {
        let state = model.releases[id] ?? .init()
        let ids = Set(known.map(\.id))
        let rows = (known + state.items.filter { !ids.contains($0.id) }).filter { $0.id != excluding }
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { t in
                ReleaseRow(torrent: t, isOpen: showsDetails ? open.contains(t.id) : nil) {
                    if open.remove(t.id) == nil { open.insert(t.id) }
                }
                if open.contains(t.id) {
                    DetailBody(torrent: t, inline: true, offersReleases: false, shown: shown).padding(.leading, 22).padding(.bottom, 14)
                }
                Divider()
            }
            footer(state, isEmpty: rows.isEmpty).padding(.vertical, 10)
        }
    }

    @ViewBuilder private func footer(_ state: AppModel.Releases, isEmpty: Bool) -> some View {
        if state.loading {
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Kiadások keresése…").foregroundStyle(.secondary) }
        } else if let error = state.error {
            HStack {
                Text(error.message).foregroundStyle(.red)
                if error.signedOut { Button("Bejelentkezés") { model.login() } }
                if !searches.isEmpty { Button("Újra") { model.loadReleases(id, searches) } }
            }
        } else if state.page > 0 {
            HStack {
                if isEmpty {
                    Text(state.hasMore ? "Eddig nincs megfelelő kiadás." : emptyText).foregroundStyle(.secondary)
                } else if state.emptyPage, state.hasMore {
                    Text("Az utolsó oldalon nem volt megfelelő kiadás.").foregroundStyle(.secondary)
                }
                if state.hasMore { Button("Több") { model.loadReleases(id, searches) } }
            }
        } else if !searches.isEmpty {
            // A kategóriák átállítása törölte a korábbi eredményt.
            Button("Kiadások keresése") { model.loadReleases(id, searches) }
        }
    }
}

/// Borítók rácsban, a rács saját nagyításával.
struct CoverGrid<Content: View, Footer: View>: View {
    @AppStorage(SettingsKey.gridScale) private var gridScale = 1.0
    @AppStorage(SettingsKey.gridDetails) private var place = DetailPlace.popup
    @Environment(\.gridTarget) private var target
    /// A csempék a megadott szélességgel.
    @ViewBuilder let content: (CGFloat) -> Content
    @ViewBuilder let footer: Footer
    private struct Layout: Equatable { var width: CGFloat; var columns: Int }
    /// A legfelső csempe, hogy nagyításkor ne ugorjon el a hely.
    @State private var top: String?
    @State private var settled: Layout?

    var body: some View {
        GeometryReader { geo in
            // A mindig látható görgetősáv is helyet foglal.
            let bar = NSScroller.preferredScrollerStyle == .legacy ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
            let space = max(geo.size.width - 40 - bar, 1), width = min(170 * gridScale, space).rounded(.down)
            // Pontosan az oszlopok szélessége, hogy a szakaszcímek is a borítókhoz igazodjanak.
            let columns = max(Int((space + 18) / (width + 18)), 1)
            let layout = Layout(width: width, columns: columns)
            ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(width), spacing: 18, alignment: .top), count: columns), spacing: 22) {
                    content(width).environment(\.detailPlace, place).environment(\.gridColumns, columns)
                }
                .scrollTargetLayout()
                .frame(width: CGFloat(columns) * (width + 18) - 18)
                .padding(.vertical, 20).frame(maxWidth: .infinity)
                LazyVStack { footer }
            }
            // Csak az elrendezés váltásakor kap célt. Állandó céllal minden frissítés (például egy csillag)
            // újra odagörgetne, és a szakaszok becsült magassága miatt a lap elugrana és újraépülne.
            .scrollPosition(id: Binding { settled == nil || settled == layout ? nil : top } set: { top = $0 ?? top }, anchor: .top)
            // A becsült magasságok miatt csak pár lépésben talál oda, ezért a cél még egy kicsit megmarad.
            .task(id: layout) {
                if settled != nil { try? await Task.sleep(for: .milliseconds(400)) }
                if !Task.isCancelled { settled = layout }
            }
            // A lap a borító sora alatt nyílik, ezért a sor kerül felülre, különben a képernyő alá eshetne.
            .onChange(of: target) { _, new in
                guard place == .below, let new else { return }
                DispatchQueue.main.async { proxy.scrollTo(new, anchor: UnitPoint(x: 0.5, y: 0.02)) }
            }
            }
        }
    }
}

/// A rács egy szakasza. Ha a részletek a borító alatt nyílnak, a megnyitott csempe sora után teljes szélességben ide kerülnek.
struct GridSection<Item: Identifiable, Header: View, Content: View>: View where Item.ID == String {
    @EnvironmentObject private var model: AppModel
    @Environment(\.detailPlace) private var place
    @Environment(\.gridColumns) private var columns
    let items: [Item]
    var header: Header?
    @ViewBuilder let tile: (Item) -> Content

    init(items: [Item], header: Header, @ViewBuilder tile: @escaping (Item) -> Content) { (self.items, self.header, self.tile) = (items, header, tile) }
    init(items: [Item], @ViewBuilder tile: @escaping (Item) -> Content) where Header == EmptyView { (self.items, self.tile) = (items, tile) }

    var body: some View {
        if place == .below {
            let page = model.gridPage, cut = Self.cut(items.firstIndex { $0.id == page?.itemID }, columns: columns, count: items.count)
            Section { ForEach(items[..<(cut ?? items.count)], content: tile) } header: { header } footer: {
                if cut != nil, let page {
                    ReleasePageView(page: page, place: .below) { Button("Bezárás") { model.closeGridPage() } }
                        .id(page.id).background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12))
                }
            }
            if let cut, cut < items.count { Section { ForEach(items[cut...], content: tile) } }
        } else if let header {
            Section { ForEach(items, content: tile) } header: { header }
        } else {
            ForEach(items, content: tile)
        }
    }

    /// A megnyitott csempe sorának vége.
    static func cut(_ open: Int?, columns: Int, count: Int) -> Int? { open.map { min(($0 / columns + 1) * columns, count) } }
}

/// A torrentek filmenként, illetve évadonként egy csempével.
struct TileGrid: View {
    @EnvironmentObject private var model: AppModel
    let torrents: [Torrent]
    let paged: Bool

    var body: some View {
        let tiles = Grouping.tiles(torrents)
        CoverGrid { width in GridSection(items: tiles) { TileView(tile: $0, width: width) } } footer: { if paged { more } }
    }

    /// A lista vége. Az oldalszám az azonosítója, ezért akkor is újra megjelenik,
    /// ha egy új oldal egyetlen új csempét sem hozott.
    @ViewBuilder private var more: some View {
        if model.loading {
            ProgressView().padding()
        } else if model.hasMore {
            if model.pagesWithoutTile < 5 {
                Color.clear.frame(height: 1).id(model.page).onAppear { model.loadMore() }
            } else {
                Button("Több betöltése") { model.loadMore() }.padding()
            }
        }
    }
}

/// Borító, alatta cím és egy sor adat; a borító és a szöveg is megnyitja.
struct CoverTile<Cover: View, Info: View>: View {
    let title: String
    let width: CGFloat
    var scale: CGFloat
    /// nil, ha a lap felugró ablakban nyílik, és a csempén nem kell jelölni.
    var isOpen: Bool?
    let open: () -> Void
    @ViewBuilder let cover: Cover
    @ViewBuilder let info: Info

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            // Külön elem, mert sikertelen betöltésnél a kattintás újratölti a képet.
            cover.frame(width: width, height: width * 1.5)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay { if isOpen == true { RoundedRectangle(cornerRadius: 10).inset(by: -4).stroke(Color.accentColor, lineWidth: 3) } }
                .onTapGesture(perform: open)
            Button(action: open) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 12 * scale, weight: .semibold)).lineLimit(2).multilineTextAlignment(.leading)
                    HStack(spacing: 8) { info }.font(.system(size: 11 * scale)).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help(title).accessibilityValue(isOpen.map { $0 ? "Megnyitva" : "" } ?? "")
        }
        .frame(width: width)
    }
}

/// A rácsban a szöveg lassabban nő a borítónál, hogy a cím olvasható maradjon.
func coverTextScale(_ width: CGFloat) -> CGFloat {
    let zoom = width / 170
    return zoom > 1 ? 1 + (zoom - 1) * 0.4 : zoom
}

struct TileView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.detailPlace) private var place
    let tile: Tile
    let width: CGFloat

    var body: some View {
        let t = tile.first, page = ReleasePage(source: .tile(tile))
        CoverTile(title: t.readableTitle, width: width, scale: coverTextScale(width), isOpen: place == .popup ? nil : model.gridPage?.id == page.id) {
            model.open(page, in: place)
        } cover: {
            TileCover(tile: tile, height: width * 1.5)
        } info: {
            if let year = t.releaseYear { Text(verbatim: "\(year)").foregroundStyle(.secondary) }
            if let s = t.seasons {
                Text(s.count == 1 ? "\(s.lowerBound). évad" : "\(s.lowerBound)–\(s.upperBound). évad").foregroundStyle(.secondary)
            }
            if let score = tile.torrents.lazy.compactMap({ model.score($0) }).first { ScoreView(score: score) }
        }
        .overlay(alignment: .topLeading) { SeenMark(subject: .torrents(tile.torrents), onCover: true).font(.system(size: 20 * min(max(coverTextScale(width), 1), 1.8))).allowsHitTesting(false) }
    }
}

/// Az első olyan kiadás borítója, amelyiknek van, és a kategóriájában nincs kikapcsolva a kép.
private struct TileCover: View {
    @EnvironmentObject private var model: AppModel
    let tile: Tile
    let height: CGFloat

    var body: some View {
        let allowed = tile.torrents.filter { model.applied.showsImage($0.type) }
        CoverView(torrent: allowed.first ?? tile.first, url: allowed.lazy.compactMap(\.coverURL).first, height: height)
    }
}

/// Egy film kiadásainak lapja: a rács csempéjéből vagy a TMDB listáiból nyílik.
struct ReleasePage: Identifiable {
    enum Source { case tile(Tile), film(TMDB.Film), upcoming(Upcoming), episode(UpNext) }
    let source: Source
    var id: String {
        switch source {
        case .upcoming(let u): "upcoming:\(u.id)"
        // Nem lehet azonos a csempéével, különben a rács nem rajzolja ki.
        case .episode(let u): "episode:\(u.id)"
        default: releasesID
        }
    }
    /// Ugyanannak a filmnek a találatai mindkét lapján közösek.
    var releasesID: String {
        switch source {
        case .tile(let t): "tile:\(t.id)"
        case .film(let f): "film:\(f.id)"
        case .upcoming(let u): "film:\(u.id)"
        case .episode(let u): "\(u.id)|\(u.episode.code)"
        }
    }
    /// A csempe azonosítója a rácsban.
    var itemID: String {
        switch source {
        case .tile(let t): t.id
        case .film(let f): f.id
        case .upcoming(let u): u.id
        case .episode(let u): u.id
        }
    }
    /// A TMDB filmje, aminek leírása és előzetese is lehet.
    var film: TMDB.Film? {
        switch source {
        case .tile: nil
        case .film(let f): f
        case .upcoming(let u): u.film
        case .episode(let u): u.film
        }
    }
    /// Csak közelgő filmnél van; ott a keresés is gombra vár.
    var release: TMDB.Release? { if case .upcoming(let u) = source { u.release } else { nil } }
    var searchesOnOpen: Bool { release == nil }
}

/// Egy film vagy évad összes kiadása. A megnyitása indítja a keresést, egy közelgő filmnél viszont csak a gomb.
struct ReleasePageView<Controls: View>: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.rowScale) private var scale
    @Environment(\.loadDelay) private var delay
    let page: ReleasePage
    /// A borító alatt a rácscsal együtt gördül, máshol magában.
    let place: DetailPlace
    /// A fejléc gombjai.
    @ViewBuilder let controls: Controls
    @AppStorage(SettingsKey.tmdbOverview) private var tmdbOverview = true
    @State private var info = TileInfo()
    @State private var attempt = 0

    var body: some View {
        VStack(spacing: 0) {
            // Az oldalsó oszlop keskeny, ott a gombok a cím fölé kerülnek.
            VStack(alignment: .trailing, spacing: 8) {
                if place == .side { HStack { controls } }
                HStack(alignment: .top, spacing: 16) {
                    heading
                    Spacer(minLength: 0)
                    if place != .side { controls }
                }
            }
            .padding(20)
            Divider()
            if place == .below { content } else { ScrollView { content } }
        }
        // Az innen nyíló filmek már a lap fölé kerülnek.
        .environment(\.detailPlace, .popup)
        .task(id: "\(attempt)|\(tmdbOverview)|\(model.tmdbRevision)") {
            guard case .tile(let tile) = page.source else { return }
            info = TileInfo()
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await TileLookup(model, showsTMDBText: tmdbOverview).load(tile, imdbID: tile.torrents.lazy.compactMap { model.imdbID($0) }.first) { info = $0 }
        }
        .task {
            guard page.searchesOnOpen else { return }
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            if case .episode(let u) = page.source { model.loadEpisode(u, id: page.releasesID) } else if let film = page.film {
                model.loadFilm(film, id: page.releasesID)
            } else if model.releases[page.releasesID] == nil {
                model.loadReleases(page.releasesID, searches)
            }
        }
    }

    @ViewBuilder private var heading: some View {
        switch page.source {
        case .tile(let tile):
            if tile.torrents.contains(where: { model.applied.showsImage($0.type) }) {
                TileCover(tile: tile, height: 120).frame(width: 80, height: 120).clipShape(RoundedRectangle(cornerRadius: 8))
            }
            heading(tile.first.readableTitle, tile.first.releaseYear, nil,
                    tile.torrents.lazy.compactMap { model.score($0) }.first.map { ScoreView(score: $0) },
                    tile.torrents.count == 1 || !tile.first.isSeries ? SeenButton(tile.first, imdbID: tile.torrents.lazy.compactMap { model.imdbID($0) }.first) : nil)
            if let film = info.film { FilmStar(film: film).font(.system(size: 17 * min(scale, 1.5))) }
        case .film(let film): filmHeading(film)
        case .upcoming(let u): filmHeading(u.film)
        case .episode(let u):
            FilmCover(film: u.searchFilm, height: 120).frame(width: 80, height: 120).clipShape(RoundedRectangle(cornerRadius: 8))
            heading(u.title, nil, [u.status, u.name].filter { !$0.isEmpty }.joined(separator: " – "), nil, u.isOut ? SeenButton(ids: u.ids, episodes: [u.episode]) : nil)
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let film = page.film {
                FilmInfo(film: film, release: page.release,
                         search: page.searchesOnOpen || model.releases[page.releasesID] != nil ? nil : { model.loadFilm(film, id: page.releasesID) })
                    .padding(.top, 20)
                if page.searchesOnOpen || model.releases[page.releasesID] != nil { Divider() }
            }
            if case .tile = page.source, !TileInfoView.isEmpty(info) {
                TileInfoView(info: info) { attempt += 1 }.padding(.top, 20).padding(.bottom, 14)
                Divider()
            }
            if page.searchesOnOpen || model.releases[page.releasesID] != nil {
                ReleaseList(id: page.releasesID, searches: searches, known: known, showsDetails: true, shown: info.description, emptyText: emptyText)
            }
        }
        .padding(.horizontal, 20)
    }

    @ViewBuilder private func filmHeading(_ film: TMDB.Film) -> some View {
        FilmCover(film: film, height: 120).frame(width: 80, height: 120).clipShape(RoundedRectangle(cornerRadius: 8))
        heading(film.title, film.year, film.originalTitle == film.title ? nil : film.originalTitle,
                film.score.map { ScoreView(score: $0, source: "TMDB") },
                film.series ? nil : SeenButton(ids: MediaIDs(film, imdbID: model.favourites.film(film.id)?.imdbID)))
        FilmStar(film: film).font(.system(size: 17 * min(scale, 1.5)))
    }

    private func heading(_ title: String, _ year: Int?, _ other: String?, _ score: ScoreView?, _ seen: SeenButton?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Headline(title: title, year: year).font(.system(size: 17 * scale, weight: .bold)).lineLimit(place == .side ? 4 : 2)
            if let other, !other.isEmpty { Text(other).foregroundStyle(.secondary).lineLimit(1) }
            score
            seen
        }
        .font(.system(size: 13 * scale))
    }

    private var known: [Torrent] {
        if case .tile(let tile) = page.source { tile.torrents } else { [] }
    }

    private var emptyText: String {
        switch page.source {
        case .tile: "Nincs másik kiadás."
        case .episode: "Ez a rész még nincs fent az nCore-on"
        case .film, .upcoming: "Még nincs fent az nCore-on"
        }
    }

    private var searches: [ReleaseSearch] {
        switch page.source {
        case .tile(let tile):
            [ReleaseSearch(for: tile.first, imdbID: tile.torrents.lazy.compactMap(\.imdbID).first)].compactMap { $0 }
        case .film, .upcoming, .episode: model.filmSearches[page.releasesID] ?? []
        }
    }
}
