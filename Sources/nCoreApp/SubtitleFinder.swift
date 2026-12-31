import NCoreKit
import SwiftUI

/// Feliratkeresés torrent nélkül: előbb a cím, utána a kiválasztott film vagy sorozat feliratai.
@MainActor
final class SubtitleFinder: ObservableObject {
    /// A találatok helye a közös feliratkezelőben.
    static let id = "subdl-kereso"
    static let storage = "subtitleLanguages"

    @Published var text = ""
    /// nil: film és sorozat is.
    @Published var series: Bool?
    @Published var season = ""
    @Published var episode = ""
    @Published var languages: [Subtitle.Language] { didSet { defaults.set(languages.map(\.rawValue), forKey: Self.storage) } }
    @Published private(set) var titles: [SubtitleTitle]?
    @Published private(set) var selected: SubtitleTitle?
    @Published private(set) var loading = false
    @Published private(set) var error: SubDLError?
    private(set) var query: SubtitleQuery?

    let center: SubtitleCenter
    private let search: (String, Bool?) async throws -> [SubtitleTitle]
    private let defaults: UserDefaults
    private var task: Task<Void, Never>?

    init(center: SubtitleCenter, defaults: UserDefaults = .standard,
         search: @escaping (String, Bool?) async throws -> [SubtitleTitle] = { try await Services.subdl.titles($0, series: $1) }) {
        self.center = center
        self.defaults = defaults
        self.search = search
        let saved = (defaults.stringArray(forKey: Self.storage) ?? []).compactMap(Subtitle.Language.init(rawValue:))
        languages = saved.isEmpty ? Subtitle.Language.standard : saved
    }

    func submit() {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // A SubDL legalább két betűt kér.
        guard text.count > 1 else { return }
        task?.cancel()
        clearSelection()
        titles = nil
        error = center.hasKey ? nil : .noKey
        guard center.hasKey else { return }
        loading = true
        task = Task {
            do {
                let found = try await search(text, series)
                guard !Task.isCancelled else { return }
                titles = found
                if found.count == 1 { select(found[0]) }
            } catch {
                guard !Task.isCancelled else { return }
                self.error = error as? SubDLError ?? .failed
            }
            loading = false
        }
    }

    func select(_ t: SubtitleTitle) {
        clearSelection()
        selected = t
        // Sorozatnál előbb az évadot és a részt lehet megadni.
        if !t.series { find() }
    }

    func clearSelection() {
        selected = nil
        query = nil
        season = ""
        episode = ""
        center.forget(Self.id)
    }

    func find() {
        guard let t = selected else { return }
        // Mindig a megszokott sorrendben, nem a bejelölés sorrendjében.
        let order = Subtitle.Language.allCases.filter(languages.contains)
        let q = SubtitleQuery(t, season: number(season), episode: number(episode), languages: order)
        query = q
        center.forget(Self.id)
        center.search(q, for: Self.id)
    }

    func toggle(_ l: Subtitle.Language) {
        if let i = languages.firstIndex(of: l) { if languages.count > 1 { languages.remove(at: i) } } else { languages.append(l) }
    }

    private func number(_ s: String) -> Int? { Int(s.trimmingCharacters(in: .whitespaces)).flatMap { (1...9999).contains($0) ? $0 : nil } }
}

struct SubtitleFinderView: View {
    @ObservedObject var finder: SubtitleFinder
    @ObservedObject var center: SubtitleCenter
    @Environment(\.rowScale) private var scale

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                FlowLayout(spacing: 8, lineSpacing: 6) {
                    Picker("Mit keressen", selection: $finder.series) {
                        Text("Mind").tag(Bool?.none)
                        Text("Film").tag(Bool?.some(false))
                        Text("Sorozat").tag(Bool?.some(true))
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                    Menu("Nyelv: \(languageText)") {
                        ForEach(Subtitle.Language.allCases, id: \.self) { l in
                            Toggle(l.label, isOn: Binding { finder.languages.contains(l) } set: { _ in finder.toggle(l) })
                        }
                    }
                    .fixedSize()
                    if finder.titles != nil || finder.error != nil { Button("Keresés újra") { finder.submit() }.disabled(finder.text.trimmingCharacters(in: .whitespaces).count < 2) }
                }
                .font(.system(size: 13))
                content
            }
            .font(.system(size: 13 * scale)).frame(maxWidth: .infinity, alignment: .leading).padding(20)
        }
    }

    private var languageText: String {
        let names = Subtitle.Language.allCases.filter(finder.languages.contains).map { $0.label.lowercased() }
        return names.count > 3 ? "\(names.count) kiválasztva" : names.joined(separator: ", ")
    }

    @ViewBuilder private var content: some View {
        if !center.hasKey {
            FlowLayout(spacing: 8) {
                Text(SubDLError.noKey.localizedDescription).foregroundStyle(.secondary)
                SettingsLink { Text("Beállítások megnyitása") }
            }
        } else if finder.loading {
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Cím keresése a SubDL-en…").foregroundStyle(.secondary) }
        } else if let error = finder.error, error != .noKey {
            FlowLayout(spacing: 8) {
                Text(error.localizedDescription).foregroundStyle(.red)
                if error == .badKey { SettingsLink { Text("Beállítások megnyitása") } }
            }
        } else if let t = finder.selected {
            selection(t)
        } else if let titles = finder.titles {
            if titles.isEmpty {
                Text("Nincs ilyen című film vagy sorozat a SubDL-en.").foregroundStyle(.secondary)
            } else {
                Text("Melyikhez keresel feliratot?").font(.system(size: 15 * scale, weight: .bold))
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(titles) { t in
                        Divider()
                        Button { finder.select(t) } label: { TitleRow(title: t) }.buttonStyle(.plain)
                    }
                }
            }
        } else {
            Text("Írd be fent a film vagy a sorozat címét, és nyomj Entert.").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func selection(_ t: SubtitleTitle) -> some View {
        TitleRow(title: t, isHeading: true)
        FlowLayout(spacing: 8, lineSpacing: 6) {
            if t.series {
                number("Évad", $finder.season)
                number("Rész", $finder.episode).disabled(finder.season.isEmpty)
            }
            Button("Feliratok keresése") { finder.find() }
            if (finder.titles?.count ?? 0) > 1 { Button("Másik cím") { finder.clearSelection() } }
        }
        if t.series, finder.query == nil { Text("Az évad és a rész elhagyható. Csak az évadot megadva a teljes évad feliratai is látszanak.").foregroundStyle(.secondary) }
        if let q = finder.query { SubtitleSection(center: center, id: SubtitleFinder.id, query: q) }
    }

    private func number(_ name: String, _ value: Binding<String>) -> some View {
        HStack(spacing: 5) {
            Text(name)
            TextField(name, text: value).labelsHidden().textFieldStyle(.roundedBorder).frame(width: 52 * scale).onSubmit { finder.find() }
        }
    }
}

private struct TitleRow: View {
    @Environment(\.rowScale) private var scale
    let title: SubtitleTitle
    var isHeading = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Headline(title: title.name, year: title.year).font(.system(size: (isHeading ? 17 : 13) * scale, weight: isHeading ? .bold : .semibold))
            FlowLayout(spacing: 10) {
                Text(title.series ? "Sorozat" : "Film")
                if let o = title.originalName { Text(o) }
                if let n = title.count { Text("\(n) felirat") }
            }
            .font(.system(size: 11 * scale)).foregroundStyle(.secondary)
        }
        .padding(.vertical, isHeading ? 0 : 7).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }
}
