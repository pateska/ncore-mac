import NCoreKit
import SwiftUI

struct FilmCover: View {
    let film: TMDB.Film
    let height: CGFloat

    var body: some View { RemoteImage(sources: film.poster.map { [.poster($0)] } ?? [], edge: height) }
}

/// A filmet menti, nem egy torrentet; minden helyen ugyanazt az állapotot mutatja.
struct FilmStar: View {
    @EnvironmentObject private var model: AppModel
    let film: TMDB.Film
    var onCover = false

    var body: some View {
        let on = model.favourites.film(film.id) != nil
        let text = on ? "Eltávolítás a kedvencekből" : "Hozzáadás a kedvencekhez"
        Button { model.toggleFavourite(film) } label: {
            Image(systemName: on ? "star.fill" : "star").foregroundStyle(on ? AnyShapeStyle(.yellow) : onCover ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
        }
        .buttonStyle(.borderless).help(text).accessibilityLabel("\(film.title): \(text)")
    }
}

/// Fent van-e már a mentett film az nCore-on.
struct FilmState: View {
    let status: SavedFilm.Status

    var body: some View {
        switch status {
        case .available: Label("Fent van", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .missing: Label("Még nincs fent", systemImage: "clock").foregroundStyle(.secondary)
        case .unknown: Label("Még nem ellenőrizve", systemImage: "questionmark.circle").foregroundStyle(.secondary)
        }
    }
}

/// Mentett film sora a kedvencek listájában.
struct FilmRow: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.rowScale) private var scale
    let saved: SavedFilm

    var body: some View {
        let film = saved.film, s = min(scale, 1.4)
        let open = { model.open(.init(source: .film(film))) }
        HStack(spacing: 12) {
            FilmCover(film: film, height: 88 * s).frame(width: 60 * s, height: 88 * s)
                .clipShape(RoundedRectangle(cornerRadius: 6)).onTapGesture(perform: open)
            Button(action: open) {
                VStack(alignment: .leading, spacing: 4 * scale) {
                    Headline(title: film.title, year: film.year, seen: .film(film)).font(.system(size: 13 * scale, weight: .semibold)).lineLimit(2)
                    if !film.originalTitle.isEmpty, film.originalTitle != film.title {
                        Text(film.originalTitle).foregroundStyle(.secondary).lineLimit(1)
                    }
                    FlowLayout(spacing: 10 * scale, lineSpacing: 3 * scale) {
                        FilmState(status: saved.status)
                        if film.series { Text("Sorozat") }
                        if let score = film.score { ScoreView(score: score, source: "TMDB") }
                    }
                }
                .font(.system(size: 11 * scale))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            FilmStar(film: film).font(.system(size: 17 * min(scale, 1.5)))
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Egy TMDB-n talált film; az nCore-on csak a megnyitása után keres.
struct FilmTile: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.detailPlace) private var place
    let film: TMDB.Film
    let width: CGFloat
    let scale: CGFloat
    /// A kedvencek között az is látszik, fent van-e már.
    var status: SavedFilm.Status?
    /// Közelgő filmnél az év helyett a dátum látszik, és a kattintás nem keres az nCore-on.
    var upcoming: Upcoming?

    var body: some View {
        let page = ReleasePage(source: upcoming.map { .upcoming($0) } ?? .film(film))
        CoverTile(title: film.title, width: width, scale: scale, isOpen: place == .popup ? nil : model.gridPage?.id == page.id) {
            model.open(page, in: place)
        } cover: {
            FilmCover(film: film, height: width * 1.5)
        } info: {
            VStack(alignment: .leading, spacing: 2) {
                if let release = upcoming?.release {
                    HStack(spacing: 6) {
                        Text(release.day.short)
                        if release.isAmerican { AmericanMark() }
                    }
                    .foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 8) {
                        if let year = film.year { Text(verbatim: "\(year)").foregroundStyle(.secondary) }
                        if let score = film.score { ScoreView(score: score, source: "TMDB") }
                    }
                }
                if let status { FilmState(status: status) }
            }
        }
        .overlay(alignment: .topLeading) { SeenMark(subject: .film(film), onCover: true).font(.system(size: 20 * min(max(scale, 1), 1.8))).allowsHitTesting(false) }
        // A borítón kívül, hogy a csillag kattintása ne nyissa meg a filmet.
        .overlay(alignment: .topTrailing) {
            FilmStar(film: film, onCover: true).font(.system(size: 14 * min(max(scale, 1), 1.8)))
                .padding(6).background(.black.opacity(0.6), in: Circle()).padding(6)
        }
    }
}

/// A dátum amerikai, mert magyar még nincs.
struct AmericanMark: View {
    var body: some View {
        Text("US").bold().padding(.horizontal, 4).overlay { RoundedRectangle(cornerRadius: 3).stroke(.secondary, lineWidth: 1) }
            .help("Amerikai megjelenés, magyar dátum még nincs").accessibilityLabel("amerikai dátum")
    }
}

struct TrailerButton: View {
    @Environment(\.openURL) private var openURL
    let url: URL

    var body: some View {
        Button { openURL(url) } label: { Label("Előzetes", systemImage: "play.rectangle") }.help("Megnyitás a böngészőben")
    }
}

/// A TMDB most népszerű filmjei.
struct PopularView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        FilmListView(subject: "A népszerű filmek listája", emptyText: "A TMDB nem adott filmeket", isEmpty: model.popular.isEmpty,
                     loading: model.popularLoading || model.popularPage == 0, error: model.popularError,
                     position: model.popularHasMore ? model.popularPage : nil) {
            model.loadPopular(fresh: false)
        } more: { model.loadMorePopular() } tiles: { width in
            GridSection(items: model.popular) { FilmTile(film: $0, width: width, scale: coverTextScale(width)) }
        }
        .task(id: model.hasTMDBKey) { model.showPopular() }
    }
}

/// Digitálisan vagy lemezen hamarosan megjelenő filmek, hónapok szerint.
struct UpcomingView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let list = model.upcoming
        FilmListView(subject: "A közelgő filmek listája", emptyText: "A TMDB-n most nincs közelgő megjelenés", isEmpty: list.months.isEmpty,
                     loading: model.upcomingLoading || list.loaded == 0, error: model.upcomingError,
                     position: list.next == nil ? nil : list.loaded) {
            model.loadUpcoming(fresh: false)
        } more: { model.loadMoreUpcoming() } tiles: { width in
            ForEach(list.months) { month in
                GridSection(items: month.films, header: SectionHeading(title: month.title, note: nil, grid: true)) {
                    FilmTile(film: $0.film, width: width, scale: coverTextScale(width), upcoming: $0)
                }
            }
        }
        .task(id: model.hasTMDBKey) { model.showUpcoming() }
    }
}

/// Egy TMDB-lista rácsa a közös hibákkal, kulcs híján magyarázattal.
struct FilmListView<Tiles: View>: View {
    @EnvironmentObject private var model: AppModel
    let subject: String
    let emptyText: String
    let isEmpty: Bool
    let loading: Bool
    let error: String?
    /// Meddig van betöltve; nil, ha nincs több.
    let position: Int?
    let retry: () -> Void
    let more: () -> Void
    @ViewBuilder let tiles: (CGFloat) -> Tiles

    var body: some View {
        content.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var content: some View {
        if !model.hasTMDBKey {
            ContentUnavailableView {
                Label("TMDB-kulcs kell hozzá", systemImage: "key")
            } description: {
                Text("\(subject) a TMDB-ről jön. Ehhez egy saját, ingyenes kulcsot kell megadnod a Beállításokban.")
            } actions: { SettingsLink { Text("Beállítások megnyitása") } }
        } else if isEmpty {
            if let error {
                ContentUnavailableView {
                    Label("A lista nem tölthető be", systemImage: "exclamationmark.triangle")
                } description: { Text(error) } actions: {
                    Button("Újra", action: retry)
                    SettingsLink { Text("Beállítások") }
                }
            } else if loading {
                ProgressView()
            } else {
                ContentUnavailableView(emptyText, systemImage: "film")
            }
        } else {
            CoverGrid(content: tiles) { footer }
        }
    }

    @ViewBuilder private var footer: some View {
        if loading {
            ProgressView().padding()
        } else if let error {
            HStack { Text(error).foregroundStyle(.red); Button("Újra", action: more) }.padding()
        } else if let position {
            Color.clear.frame(height: 1).id(position).onAppear(perform: more)
        }
    }
}

/// Egy film leírása és gombjai a saját lapján, közelgő filmnél a dátumával. Az nCore-kereséstől függetlenül töltődik.
struct FilmInfo: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.rowScale) private var scale
    @Environment(\.loadDelay) private var delay
    let film: TMDB.Film
    var release: TMDB.Release?
    /// A keresőgomb művelete; nil, ha a keresés magától indul, vagy már elindult.
    var search: (() -> Void)?
    @State private var overview: String?
    @State private var trailer: URL?
    @State private var status = Status.loading
    @State private var attempt = 0
    private enum Status: Equatable { case loading, loaded, failed(String) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let release {
                HStack(spacing: 8) {
                    Text(release.kind == .digital ? "Digitális megjelenés:" : "Megjelenés lemezen:").foregroundStyle(.secondary)
                    Text(release.day.long).bold()
                    if release.isAmerican { AmericanMark() }
                }
            }
            switch status {
            // Mentett film kulcs nélkül is megnyitható.
            case _ where !model.hasTMDBKey: Text("A leíráshoz TMDB-kulcs kell, a Beállításokban adhatod meg.").foregroundStyle(.secondary)
            case .loading: ProgressView().controlSize(.small)
            case .failed(let text): HStack { Text(text).foregroundStyle(.red); Button("Újra") { attempt += 1 } }
            case .loaded:
                VStack(alignment: .leading, spacing: 4) {
                    if let overview {
                        Text(overview).textSelection(.enabled)
                        Text("Leírás: TMDB").font(.system(size: 10 * scale)).foregroundStyle(.secondary)
                    } else {
                        Text("\(film.series ? "Ehhez a sorozathoz" : "Ehhez a filmhez") még nincs leírás.").foregroundStyle(.secondary)
                    }
                }
            }
            if trailer != nil || search != nil {
                FlowLayout(spacing: 8) {
                    if let trailer { TrailerButton(url: trailer) }
                    if let search { Button(action: search) { Label("Keresés az nCore-on", systemImage: "magnifyingglass") } }
                }
            }
        }
        .font(.system(size: 13 * scale)).frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 14)
        .task(id: [attempt, model.hasTMDBKey ? 1 : 0]) {
            guard model.hasTMDBKey else { trailer = nil; return }
            status = .loading
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            do {
                overview = try await model.filmOverview(film)
                status = .loaded
            } catch {
                if !Task.isCancelled { status = .failed(error.localizedDescription) }
                return
            }
            // Külön kérés is lehet, ezért a leírás nem vár rá.
            trailer = await model.filmTrailer(film)
        }
    }
}

/// Hasonló filmek vízszintesen görgethető borítósora a részletekben.
struct SimilarRow: View {
    @Environment(\.rowScale) private var scale
    let state: AppModel.Similar
    let retry: () -> Void

    var body: some View {
        if state.loading {
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Keresés a TMDB-n…").foregroundStyle(.secondary) }
        } else if let error = state.error {
            HStack { Text(error).foregroundStyle(.red); Button("Újra", action: retry) }
        } else if state.films.isEmpty {
            Text("A TMDB nem ajánl hasonlót.").foregroundStyle(.secondary)
        } else {
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(state.films) { FilmTile(film: $0, width: 110 * min(scale, 1.5), scale: scale) }
                }
                .padding(.bottom, 8)
            }
            .textSelection(.disabled)
        }
    }
}
