import NCoreKit
import SwiftUI

/// A Felfedezés állapota: szűrők vagy cím szerinti keresés a TMDB-n.
@MainActor
final class DiscoverCenter: ObservableObject {
    @Published var filter: DiscoverFilter { didSet { if filter != oldValue { save(); changed() } } }
    @Published var text = "" { didSet { if DiscoverRequest(text: text, filter: filter) != DiscoverRequest(text: oldValue, filter: filter) { changed() } } }
    @Published private(set) var films: [TMDB.Film] = []
    @Published private(set) var page = 0
    @Published private(set) var hasMore = false
    @Published private(set) var loading = false
    @Published private(set) var error: String?
    /// Műfajok külön filmhez (false) és sorozathoz (true).
    @Published private(set) var genres: [Bool: [Genre]] = [:]
    @Published private(set) var genresFailed = false

    typealias Fetch = @Sendable (DiscoverRequest, Int) async throws -> TMDB.FilmPage
    private let fetch: Fetch
    private let fetchGenres: @Sendable (Bool) async throws -> [Genre]
    private let wait: @Sendable () async throws -> Void
    private let defaults: UserDefaults
    private var task: Task<Void, Never>?
    private var ready = false
    static let storage = "discoverFilter"

    init(defaults: UserDefaults = .standard,
         fetch: @escaping Fetch = { try await Services.tmdb.discover($0, page: $1, today: Day(Date())) },
         genres: @escaping @Sendable (Bool) async throws -> [Genre] = { try await Services.tmdb.genres(series: $0) },
         wait: @escaping @Sendable () async throws -> Void = { try await Task.sleep(for: .milliseconds(450)) }) {
        self.defaults = defaults
        self.fetch = fetch
        fetchGenres = genres
        self.wait = wait
        filter = defaults.data(forKey: Self.storage).flatMap { try? JSONDecoder().decode(DiscoverFilter.self, from: $0) } ?? DiscoverFilter()
    }

    private func save() { defaults.set(try? JSONEncoder().encode(filter), forKey: Self.storage) }

    /// Cím szerinti keresésnél a szűrők nem számítanak.
    var searchesTitle: Bool { if case .title = DiscoverRequest(text: text, filter: filter) { true } else { false } }

    /// A lap megjelenésekor; addig semmit nem kér le.
    func show() {
        ready = true
        loadGenres()
        if page == 0, !loading { start(delayed: false) }
    }

    func refresh() { start(delayed: false) }

    /// Kulcscserekor a régi eredmény nem marad meg.
    func reset() {
        task?.cancel()
        (films, page, hasMore, loading, error) = ([], 0, false, false, nil)
        genres = [:]
        if ready { show() }
    }

    private func changed() {
        guard ready else { return }
        loadGenres()
        start(delayed: true)
    }

    /// Mindig a legutóbbi beállítás eredménye látszik: a korábbi kérés válasza már nem kerülhet be.
    private func start(delayed: Bool) {
        task?.cancel()
        loading = true
        task = Task {
            if delayed { do { try await wait() } catch { return } }
            guard !Task.isCancelled else { return }
            (films, page, hasMore, error) = ([], 0, false, nil)
            await load(1)
        }
    }

    func loadMore() {
        // Hiba után is innen folytatja.
        guard !loading, page == 0 || hasMore else { return }
        loading = true
        let next = page + 1
        task = Task { await load(next) }
    }

    private func load(_ next: Int) async {
        error = nil
        do {
            let result = try await fetch(DiscoverRequest(text: text, filter: filter), next)
            guard !Task.isCancelled else { return }
            let known = Set(films.map(\.id))
            films += result.films.filter { !known.contains($0.id) }
            page = next
            // A TMDB 500 oldalnál többet nem ad.
            hasMore = next < min(result.pages, 500)
        } catch {
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription
        }
        loading = false
    }

    func loadGenres() {
        let series = filter.series
        guard genres[series] == nil else { return }
        genresFailed = false
        Task {
            do { genres[series] = try await fetchGenres(series) } catch { genresFailed = true }
        }
    }
}

struct DiscoverView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var center: DiscoverCenter

    var body: some View {
        VStack(spacing: 0) {
            if model.hasTMDBKey {
                DiscoverBar(center: center).padding(.horizontal, 20).padding(.vertical, 10)
                Divider()
            }
            FilmListView(subject: "A Felfedezés listája", emptyText: center.searchesTitle ? "Nincs ilyen című \(center.filter.series ? "sorozat" : "film")" : "Ezekkel a szűrőkkel nincs találat",
                         isEmpty: center.films.isEmpty, loading: center.loading || (center.page == 0 && center.error == nil), error: center.error,
                         position: center.hasMore ? center.page : nil) {
                center.refresh()
            } more: { center.loadMore() } tiles: { width in
                GridSection(items: center.films) { FilmTile(film: $0, width: width, scale: coverTextScale(width)) }
            }
        }
        .task(id: model.hasTMDBKey) { if model.hasTMDBKey { center.show() } }
    }
}

/// A szűrők sora; keskeny ablakban több sorba törik.
struct DiscoverBar: View {
    @ObservedObject var center: DiscoverCenter
    @State private var showsGenres = false
    @State private var showsYears = false

    var body: some View {
        let f = center.filter
        VStack(alignment: .leading, spacing: 8) {
            FlowLayout(spacing: 8, lineSpacing: 6) {
                Picker("Mit keressen", selection: $center.filter.series) {
                    Text("Filmek").tag(false)
                    Text("Sorozatok").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Group {
                    Menu(title("Ország", f.country.flatMap { c in HungarianNames.countries.first { $0.id == c }?.name })) {
                        choices("Ország", $center.filter.country, HungarianNames.commonCountries, HungarianNames.countries)
                    }
                    Button(title("Műfaj", genreText)) { showsGenres = true }
                        .popover(isPresented: $showsGenres, arrowEdge: .bottom) { GenreList(center: center) }
                    Button(title("Év", yearText)) { showsYears = true }
                        .popover(isPresented: $showsYears, arrowEdge: .bottom) { YearRange(filter: $center.filter) }
                    Menu(title("Pontszám", f.minimumScore.map { "legalább \($0)" })) {
                        Picker("Pontszám", selection: $center.filter.minimumScore) {
                            Text("Bármennyi").tag(Int?.none)
                            ForEach([5, 6, 7, 8, 9], id: \.self) { Text("Legalább \($0)").tag(Int?.some($0)) }
                        }.pickerStyle(.inline).labelsHidden()
                    }
                    Menu(title("Eredeti nyelv", f.language.flatMap { c in HungarianNames.languages.first { $0.id == c }?.name.lowercased() })) {
                        choices("Eredeti nyelv", $center.filter.language, HungarianNames.commonLanguages, HungarianNames.languages)
                    }
                    Menu(title("Hossz", f.runtime?.label(series: f.series).lowercased())) {
                        Picker("Hossz", selection: $center.filter.runtime) {
                            Text("Bármilyen").tag(DiscoverFilter.Runtime?.none)
                            ForEach(DiscoverFilter.Runtime.allCases, id: \.self) { Text($0.label(series: f.series)).tag(DiscoverFilter.Runtime?.some($0)) }
                        }.pickerStyle(.inline).labelsHidden()
                    }
                    Menu("Sorrend: \(f.sort.label.lowercased())") {
                        Picker("Sorrend", selection: $center.filter.sort) {
                            ForEach(DiscoverFilter.Sort.allCases, id: \.self) { Text($0.label).tag($0) }
                        }.pickerStyle(.inline).labelsHidden()
                    }
                    if !f.isDefault { Button("Alaphelyzet") { center.filter = f.cleared }.help("Minden szűrő törlése") }
                }
                .fixedSize().disabled(center.searchesTitle)
            }
            if center.searchesTitle {
                // Tördelő elrendezésben a hosszú szöveg az ablakot is megnyújtaná.
                HStack(spacing: 8) {
                    Label("Cím szerinti keresésnél a szűrők és a sorrend nem számítanak.", systemImage: "info.circle").foregroundStyle(.secondary).lineLimit(2)
                    Button("Vissza a szűrőkhöz") { center.text = "" }
                }
            }
        }
        .controlSize(.regular).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func title(_ name: String, _ value: String?) -> String { value.map { "\(name): \($0)" } ?? name }

    private var genreText: String? {
        let chosen = center.filter.genres
        guard !chosen.isEmpty else { return nil }
        let names = (center.genres[center.filter.series] ?? []).filter { chosen.contains($0.id) }.map { $0.name.lowercased() }
        return chosen.count <= 2 && names.count == chosen.count ? names.joined(separator: ", ") : "\(chosen.count) kiválasztva"
    }

    private var yearText: String? {
        switch (center.filter.fromYear, center.filter.toYear) {
        case (nil, nil): nil
        case (let a?, let b?): a == b ? "\(a)" : "\(min(a, b))–\(max(a, b))"
        case (let a?, nil): "\(a)-tól"
        case (nil, let b?): "\(b)-ig"
        }
    }

    private func choices(_ name: String, _ value: Binding<String?>, _ common: [HungarianNames.Item], _ all: [HungarianNames.Item]) -> some View {
        Picker(name, selection: value) {
            Text("Bármelyik").tag(String?.none)
            Divider()
            ForEach(common) { Text($0.name).tag(String?.some($0.id)) }
            Divider()
            ForEach(all.filter { !common.contains($0) }) { Text($0.name).tag(String?.some($0.id)) }
        }.pickerStyle(.inline).labelsHidden()
    }
}

struct GenreList: View {
    @ObservedObject var center: DiscoverCenter

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let genres = center.genres[center.filter.series] {
                LazyVGrid(columns: [GridItem(.fixed(170), alignment: .leading), GridItem(.fixed(170), alignment: .leading)], alignment: .leading, spacing: 6) {
                    ForEach(genres) { g in
                        Toggle(g.name, isOn: Binding { center.filter.genres.contains(g.id) } set: { on in
                            if on { center.filter.genres.insert(g.id) } else { center.filter.genres.remove(g.id) }
                        })
                    }
                }
                Divider()
                HStack {
                    Text("Mindegyik kiválasztott műfajnak illenie kell.").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Törlés") { center.filter.genres = [] }.disabled(center.filter.genres.isEmpty)
                }
            } else if center.genresFailed {
                HStack { Text("A műfajok nem tölthetők be.").foregroundStyle(.secondary); Button("Újra") { center.loadGenres() } }
            } else { ProgressView().controlSize(.small) }
        }
        .padding(16).frame(minWidth: 200)
    }
}

private struct YearRange: View {
    @Binding var filter: DiscoverFilter

    var body: some View {
        let years = Array((1900...Calendar.current.component(.year, from: Date()) + 2).reversed())
        Form {
            picker("Ettől", $filter.fromYear, years)
            picker("Eddig", $filter.toYear, years)
            Button("Törlés") { filter.fromYear = nil; filter.toYear = nil }.disabled(filter.fromYear == nil && filter.toYear == nil)
        }
        .padding(16).frame(width: 220)
    }

    private func picker(_ name: String, _ value: Binding<Int?>, _ years: [Int]) -> some View {
        Picker(name, selection: value) {
            Text("Bármikor").tag(Int?.none)
            ForEach(years, id: \.self) { Text(verbatim: "\($0)").tag(Int?.some($0)) }
        }
    }
}
