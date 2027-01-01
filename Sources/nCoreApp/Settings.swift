import NCoreKit
import SwiftUI

enum SettingsKey {
    static let hungarianTitles = "hungarianTitles"
    /// 0.9-ig kapcsoló volt; már csak az átálláshoz kell.
    static let inlineDetails = "inlineDetails"
    static let listDetails = "listDetails"
    static let gridDetails = "gridDetails"
    static let showInfo = "showInfo"
    static let gridMode = "gridMode"
    static let textScale = "textScale"
    static let gridScale = "gridScale"
    static let watchFilms = "watchFilms"
    static let coverMode = "coverMode"
    static let tmdbOverview = "tmdbOverview"
    static let subtitleFolder = "subtitleFolder"
    static let showHitRun = "showHitRun"
    static let showWatched = "showWatched"
    static let sidebarGroups = "sidebarGroups"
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
            TMDBSettings().tabItem { Label("TMDB", systemImage: "film") }
            SubtitleSettings().tabItem { Label("Feliratok", systemImage: "captions.bubble") }
            WatchSettings().tabItem { Label("Megnézettek", systemImage: "checkmark.circle") }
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
    @AppStorage(SettingsKey.showHitRun) private var showHitRun = true
    @AppStorage(SettingsKey.hungarianTitles) private var hungarianTitles = true
    @AppStorage(SettingsKey.listDetails) private var listDetails = DetailPlace.below
    @AppStorage(SettingsKey.gridDetails) private var gridDetails = DetailPlace.popup
    @AppStorage(SettingsKey.showInfo) private var showInfo = true
    @AppStorage(SettingsKey.textScale) private var textScale = 1.0
    @AppStorage(SettingsKey.gridScale) private var gridScale = 1.0
    @AppStorage(SettingsKey.watchFilms) private var watchFilms = true
    @ObservedObject private var notifier = Notifier.shared

    var body: some View {
        Form {
            Section("Megjelenés") {
                Toggle(isOn: $hungarianTitles) {
                    Text("Magyar cím a release név helyett")
                    Text("A nyelv, a felbontás, a hang és a forrás kis jelvényként látszik a cím alatt.")
                }
            }
            Section("Részletek") {
                place("A listában", nil, $listDetails, grid: false)
                place("A rácsban", "A Folytatás, a Népszerű most, a Hamarosan és a Felfedezés is ezt követi.", $gridDetails, grid: true)
                Toggle(isOn: $showInfo) {
                    Text("Adatlap mutatása")
                    Text("Rendező, szereplők, linkek és a film többi adata.")
                }
            }
            Section("Fiókkártya") {
                Toggle(isOn: $showHitRun) {
                    Text("Hit'n'run mutatása")
                    Text("Hány torrentet kell még seedelni. Kikapcsolva csak a lista megnyitásakor kéri le.")
                }
                .onChange(of: showHitRun) { if showHitRun, model.account.hitRuns == nil, model.account.state == .signedIn { model.account.load(hitRuns: true) } }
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
        }
        .settingsForm()
    }

    private func place(_ name: String, _ note: String?, _ value: Binding<DetailPlace>, grid: Bool) -> some View {
        Picker(selection: value) {
            ForEach(DetailPlace.allCases, id: \.self) { Text($0.label(grid: grid)).tag($0) }
        } label: {
            Text(name)
            if let note { Text(note) }
        }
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
}

private struct TMDBSettings: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage(SettingsKey.coverMode) private var coverMode = TMDB.CoverMode.missing
    @AppStorage(SettingsKey.tmdbOverview) private var tmdbOverview = true

    var body: some View {
        Form {
            Section {
                Picker("Borítók a TMDB-ről", selection: $coverMode) {
                    ForEach(TMDB.CoverMode.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Toggle("Magyar filmleírás a TMDB-ről", isOn: $tmdbOverview)
            }
            Section {
                KeyField(item: .tmdb, prompt: "API-kulcs vagy olvasási token", isSet: model.hasTMDBKey) { await model.useTMDBKey($0) }
                Link("Saját, ingyenes kulcs igénylése a TMDB-n", destination: URL(string: "https://www.themoviedb.org/settings/api")!)
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("A TMDB az IMDb-azonosítót kapja meg, ennek hiányában borítóhoz a címet és az évet. A kulcs a macOS kulcskarikájában marad.")
                    HStack(spacing: 8) {
                        TMDBLogo()
                        Text("This product uses the TMDB API but is not endorsed or certified by TMDB.")
                    }
                    Text("Information courtesy of IMDb (https://www.imdb.com). Used with permission.")
                }
                .settingsNote()
            }
        }
        .settingsForm()
    }
}

private struct SubtitleSettings: View {
    @EnvironmentObject private var model: AppModel

    var body: some View { Content(center: model.subtitles) }

    private struct Content: View {
        @ObservedObject var center: SubtitleCenter
        @AppStorage(SettingsKey.subtitleFolder) private var path: String?

        var body: some View {
            let folder = path.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? SubtitleFolder.standard
            Form {
                Section {
                    KeyField(item: .subdl, prompt: "API-kulcs", isSet: center.hasKey) { await center.useKey($0) }
                    Text("A kereséshez ingyenes kulcs is elég. A gépi fordításhoz fizetős SubDL-csomag kell (Plus vagy Pro).").foregroundStyle(.secondary)
                    Link("Saját kulcs igénylése a SubDL-en", destination: SubDL.keyPage)
                } footer: {
                    Text("A SubDL az IMDb-azonosítót kapja meg, sorozatnál az évad és a rész számát is. A kulcs a macOS kulcskarikájában marad.").settingsNote()
                }
                Section {
                    LabeledContent("Feliratok mappája") {
                        VStack(alignment: .trailing, spacing: 6) {
                            Text(FileManager.default.displayName(atPath: folder.path)).lineLimit(1).truncationMode(.middle).help(folder.path)
                            HStack {
                                if path != nil { Button("Letöltések") { path = nil }.help("Vissza az alapbeállításra") }
                                Button("Módosítás…", action: choose)
                            }
                        }
                    }
                    if !FileManager.default.fileExists(atPath: folder.path) { Text("Ez a mappa most nem érhető el.").foregroundStyle(.red) }
                }
            }
            .settingsForm()
        }

        private func choose() {
            let panel = NSOpenPanel()
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.canCreateDirectories = true
            panel.directoryURL = SubtitleFolder.current
            panel.prompt = "Kiválasztás"
            panel.message = "Ide kerülnek a letöltött feliratok."
            if panel.runModal() == .OK, let url = panel.url { path = url.path }
        }
    }
}

/// Kulcs megadása vagy törlése; a mentett kulcs nem jelenik meg.
private struct KeyField: View {
    let item: Keychain
    let prompt: String
    let isSet: Bool
    let use: (String?) async -> Void
    @State private var key = ""
    @State private var failed = false

    var body: some View {
        let name = "\(item.rawValue)-kulcs", trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if isSet {
            LabeledContent(name) {
                HStack {
                    Text("Megadva").foregroundStyle(.secondary)
                    Button("Törlés") { save(nil) }
                }
            }
        } else {
            HStack {
                SecureField(name, text: $key, prompt: Text(prompt)).onSubmit { save(trimmed) }
                Button("Mentés") { save(trimmed) }.disabled(trimmed.isEmpty)
            }
        }
        if failed { Text("A kulcsot nem sikerült a kulcskarikába menteni.").foregroundStyle(.red) }
    }

    private func save(_ value: String?) {
        guard value != "" else { return }
        failed = !Keychain.write(value, to: item)
        guard !failed else { return }
        key = ""
        Task { await use(value) }
    }
}

extension View {
    func settingsForm() -> some View { formStyle(.grouped).frame(width: 500).fixedSize(horizontal: false, vertical: true) }
    func settingsNote() -> some View {
        font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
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
