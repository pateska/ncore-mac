import NCoreKit
import SwiftUI

enum SettingsKey {
    static let hungarianTitles = "hungarianTitles"
    static let inlineDetails = "inlineDetails"
    static let gridMode = "gridMode"
    static let textScale = "textScale"
    static let gridScale = "gridScale"
    static let watchFilms = "watchFilms"
    static let coverMode = "coverMode"
    static let tmdbOverview = "tmdbOverview"
}

/// A lista (és vele minden részlet) és a borítórács külön nagyítása.
enum Zoom {
    static let sliderStep = 0.05

    static func range(grid: Bool) -> ClosedRange<Double> { grid ? 0.8...4 : 0.8...1.8 }

    static func step(_ value: Double, _ direction: Double, grid: Bool) -> Double {
        let size = grid ? 0.2 : 0.1, range = range(grid: grid)
        let next = ((value + direction * size) / size).rounded() * size
        return min(max(next, range.lowerBound), range.upperBound)
    }

    /// A rács a lista korábban beállított nagyításával indul.
    static func migrate(_ d: UserDefaults = .standard) {
        guard d.object(forKey: SettingsKey.gridScale) == nil else { return }
        d.set(d.object(forKey: SettingsKey.textScale) as? Double ?? 1, forKey: SettingsKey.gridScale)
    }
}

/// Kis csúszka ikonokkal az eszköztárba és a lapok fejlécébe.
struct ZoomSlider: View {
    let grid: Bool
    @AppStorage(SettingsKey.textScale) private var textScale = 1.0
    @AppStorage(SettingsKey.gridScale) private var gridScale = 1.0

    var body: some View {
        let value = grid ? gridScale : textScale, name = grid ? "Borítók mérete" : "Szövegméret"
        HStack(spacing: 6) {
            Image(systemName: grid ? "photo" : "textformat.size.smaller").imageScale(grid ? .small : .medium).foregroundStyle(.secondary)
            // Húzás közben csak egész lépésenként rajzol újra; osztásjelek nélkül, hogy elférjen.
            Slider(value: Binding { value } set: { new in
                let v = (new / Zoom.sliderStep).rounded() * Zoom.sliderStep
                guard abs(v - value) > 0.001 else { return }
                if grid { gridScale = v } else { textScale = v }
            }, in: Zoom.range(grid: grid))
            .controlSize(.small).frame(width: 90).accessibilityLabel(name).id(grid)
            Image(systemName: grid ? "photo" : "textformat.size.larger").imageScale(grid ? .large : .medium).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 6)
        .help("\(name): \(Int((value * 100).rounded()))%")
    }
}

private struct RowScaleKey: EnvironmentKey { static let defaultValue: CGFloat = 1 }
extension EnvironmentValues {
    /// A torrentsorok és a részletek szövegének, jelvényeinek és borítóinak nagyítása.
    var rowScale: CGFloat {
        get { self[RowScaleKey.self] }
        set { self[RowScaleKey.self] = newValue }
    }
}

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        TabView {
            GeneralSettings().tabItem { Label("Általános", systemImage: "gearshape") }
            CategoryEditor().tabItem { Label("Kategóriák", systemImage: "square.grid.3x3.square") }
        }
        // Bezáráskor nem vár a szerkesztés utáni szünetre.
        .onDisappear { model.applyCategories() }
    }
}

/// Kategóriánként két kapcsoló: látszik-e, és töltődjön-e hozzá kép.
struct CategoryEditor: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Form {
            Section {
                Text("Az elrejtett kategóriák torrentjei az Összes nézetben és a keresésben sem jelennek meg.")
                Text("Kikapcsolt képnél a borító le sem töltődik. A már elmentett kedvencek mindig látszanak.").foregroundStyle(.secondary)
            }
            ForEach(Category.groups) { group in
                Section {
                    row(group.name, group.types).fontWeight(.semibold)
                    ForEach(group.children ?? []) { row($0.name, $0.types, group: group.name).padding(.leading, 16) }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 500, height: 600)
    }

    /// A főkategória kapcsolója az összes alkategóriát állítja; vegyes állapotnál vonal látszik benne.
    private func row(_ name: String, _ types: [String], group: String? = nil) -> some View {
        let full = [group, name].compactMap { $0 }.joined(separator: ", ")
        return LabeledContent(name) {
            HStack(spacing: 18) {
                Toggle("Látható", sources: flags(types, { $0.isVisible($1) }, { $0.setVisible($1, $2) }), isOn: \.self)
                    .accessibilityLabel("\(full): látható")
                Toggle("Kép", sources: flags(types, { $0.showsImage($1) }, { $0.setImage($1, $2) }), isOn: \.self)
                    .accessibilityLabel("\(full): kép")
            }
            .toggleStyle(.checkbox).foregroundStyle(.primary).fontWeight(.regular)
        }
    }

    private func flags(_ types: [String], _ get: @escaping (CategorySettings, String) -> Bool,
                       _ set: @escaping (inout CategorySettings, Bool, String) -> Void) -> Binding<[Bool]> {
        Binding { types.map { get(model.categories, $0) } } set: { new in
            var c = model.categories
            for (type, on) in zip(types, new) { set(&c, on, type) }
            model.categories = c
        }
    }
}

struct GeneralSettings: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage(SettingsKey.hungarianTitles) private var hungarianTitles = true
    @AppStorage(SettingsKey.inlineDetails) private var inlineDetails = true
    @AppStorage(SettingsKey.textScale) private var textScale = 1.0
    @AppStorage(SettingsKey.gridScale) private var gridScale = 1.0
    @AppStorage(SettingsKey.coverMode) private var coverMode = TMDB.CoverMode.missing
    @AppStorage(SettingsKey.tmdbOverview) private var tmdbOverview = true
    @AppStorage(SettingsKey.watchFilms) private var watchFilms = true
    @ObservedObject private var notifier = Notifier.shared
    @State private var key = ""
    @State private var keyError = false

    var body: some View {
        Form {
            Section("Megjelenés") {
                Toggle(isOn: $hungarianTitles) {
                    Text("Magyar cím a release név helyett")
                    Text("A nyelv, a felbontás, a hang és a forrás kis jelvényként látszik a cím alatt.")
                }
                Toggle(isOn: $inlineDetails) {
                    Text("Részletek a torrent alatt")
                    Text("Kattintásra a torrent alatt nyílnak le, külön oszlop nélkül.")
                }
            }
            Section("Nagyítás") {
                zoom("Lista", "A részletekre, a kiadásokra és az NFO-ra is érvényes.", $textScale, grid: false)
                zoom("Rács", "A borítók mérete; a szöveg lassabban nő velük.", $gridScale, grid: true)
            }
            Section("Mentett filmek") {
                Toggle(isOn: $watchFilms) {
                    Text("Értesítés, ha egy mentett film felkerül")
                    Text("Csak addig figyel, amíg az app fut. Egy filmet nagyjából 6 óránként néz meg.")
                }
                .onChange(of: watchFilms) { model.watchChanged() }
                if watchFilms, notifier.permission == .denied {
                    HStack {
                        Text("A macOS nem engedélyezi az nCore értesítéseit.").foregroundStyle(.red)
                        Spacer()
                        Button("Rendszerbeállítások") { Notifier.openSystemSettings() }
                    }
                }
            }
            .task { await notifier.refresh() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                Task { await notifier.refresh() }
            }
            Section {
                Picker("Borítók a TMDB-ről", selection: $coverMode) {
                    ForEach(TMDB.CoverMode.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Toggle("Magyar filmleírás a TMDB-ről", isOn: $tmdbOverview)
                if model.hasTMDBKey {
                    LabeledContent("TMDB-kulcs") {
                        HStack {
                            Text("Megadva").foregroundStyle(.secondary)
                            Button("Törlés") { save(nil) }
                        }
                    }
                } else {
                    HStack {
                        SecureField("TMDB-kulcs", text: $key, prompt: Text("API-kulcs vagy olvasási token"))
                            .onSubmit { save(key) }
                        Button("Mentés") { save(key) }.disabled(trimmed(key).isEmpty)
                    }
                }
                if keyError { Text("A kulcsot nem sikerült a kulcskarikába menteni.").foregroundStyle(.red) }
                Link("Saját, ingyenes kulcs igénylése a TMDB-n", destination: URL(string: "https://www.themoviedb.org/settings/api")!)
            } header: {
                Text("TMDB")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("A TMDB az IMDb-azonosítót kapja meg, ennek hiányában borítóhoz a címet és az évet. A kulcs a macOS kulcskarikájában marad.")
                    HStack(spacing: 8) {
                        TMDBLogo()
                        Text("This product uses the TMDB API but is not endorsed or certified by TMDB.")
                    }
                    Text("Information courtesy of IMDb (https://www.imdb.com). Used with permission.")
                }
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
        .frame(width: 500)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func zoom(_ name: String, _ note: String, _ value: Binding<Double>, grid: Bool) -> some View {
        LabeledContent {
            HStack {
                // Lépésköz nélkül, mert a rácsnál 64 osztásjel látszana.
                Slider(value: Binding { value.wrappedValue } set: { value.wrappedValue = ($0 / Zoom.sliderStep).rounded() * Zoom.sliderStep },
                       in: Zoom.range(grid: grid)).frame(width: 150).accessibilityLabel("Nagyítás: \(name)")
                Text("\(Int((value.wrappedValue * 100).rounded()))%").monospacedDigit().frame(width: 44, alignment: .trailing)
            }
        } label: {
            Text(name)
            Text(note)
        }
    }

    private func trimmed(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func save(_ value: String?) {
        let value = value.map(trimmed)
        guard value != "" else { return }
        keyError = !Keychain.write(value)
        guard !keyError else { return }
        key = ""
        Task { await model.useTMDBKey(value) }
    }
}

/// A TMDB hivatalos, változtatás nélküli logója; a felhasználási feltételeik kérik. Csak a kész appban van meg.
struct TMDBLogo: View {
    static let image = Bundle.main.url(forResource: "tmdb-logo", withExtension: "svg").flatMap { NSImage(contentsOf: $0) }

    var body: some View {
        if let image = Self.image {
            Link(destination: URL(string: "https://www.themoviedb.org")!) {
                Image(nsImage: image).renderingMode(.original).resizable().scaledToFit().frame(height: 12)
            }
            .help("themoviedb.org").accessibilityLabel("TMDB")
        }
    }
}
