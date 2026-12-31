import AppKit
import NCoreKit
import SwiftUI

/// Csak gombnyomásra keres; utána a helyét a feliratok listája veszi át.
struct SubtitleButton: View {
    @ObservedObject var center: SubtitleCenter
    let torrent: Torrent
    let query: SubtitleQuery

    var body: some View {
        if center.found[torrent.id] == nil {
            Button { center.search(query, for: torrent.id) } label: { Label("Feliratok", systemImage: "captions.bubble") }
                .help("Magyar és angol feliratok keresése a SubDL-en")
        }
    }
}

struct SubtitleSection: View {
    @ObservedObject var center: SubtitleCenter
    @Environment(\.rowScale) private var scale
    /// Melyik kereséshez tartozik: egy torrent azonosítója vagy a SubDL-keresőé.
    let id: String
    let query: SubtitleQuery

    var body: some View {
        if let state = center.found[id] {
            VStack(alignment: .leading, spacing: 8) {
                Text("Feliratok").font(.system(size: 13 * scale, weight: .semibold))
                if state.loading {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Keresés a SubDL-en…").foregroundStyle(.secondary) }
                } else if let error = state.error {
                    FlowLayout(spacing: 8) {
                        Text(error.localizedDescription).foregroundStyle(error == .noKey ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
                        if error == .noKey || error == .badKey { SettingsLink { Text("Beállítások megnyitása") } }
                        if error != .noKey { Button("Újra") { center.search(query, for: id) } }
                    }
                } else if state.items.isEmpty {
                    Text("Nincs hozzá \(names(state.languages)) felirat a SubDL-en.").foregroundStyle(.secondary)
                } else {
                    ForEach(state.languages, id: \.self) { l in
                        let items = state.items.filter { $0.language == l }
                        if !items.isEmpty || l == .hungarian { SubtitleGroup(center: center, id: id, language: l, items: items) }
                    }
                    if !state.languages.contains(.hungarian), state.items.contains(where: \.isTranslatable) {
                        Text("Fordítás akkor kérhető, ha a magyar feliratok között is keresel.").font(.system(size: 11 * scale)).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func names(_ l: [Subtitle.Language]) -> String {
        let n = l.map { $0.label.lowercased() }
        return n.count < 2 ? n.first ?? "" : n.dropLast().joined(separator: ", ") + " vagy " + n.last!
    }
}

/// Egy nyelv feliratai; hosszú listából először csak a legjobban illők látszanak.
private struct SubtitleGroup: View {
    @ObservedObject var center: SubtitleCenter
    @Environment(\.rowScale) private var scale
    let id: String
    let language: Subtitle.Language
    let items: [Subtitle]
    @State private var showsAll = false
    private let limit = 5

    var body: some View {
        let english = language == .english
        VStack(alignment: .leading, spacing: 0) {
            if items.isEmpty {
                Text("Magyar felirat nincs hozzá.").foregroundStyle(.secondary)
            } else {
                FlowLayout(spacing: 8) {
                    Text("\(language.label) (\(items.count))").foregroundStyle(.secondary)
                    if english, translates, let text = quotaText { Text(text).font(.system(size: 11 * scale)).foregroundStyle(.secondary) }
                }
                .padding(.bottom, 2)
                if english, center.found[id]?.hasHungarian == false {
                    if center.notEntitled {
                        note(SubDLError.notEntitled.localizedDescription)
                    } else if translates, !items.contains(where: \.isTranslatable) {
                        note("Évadcsomag nem fordítható le egyben, csak egy rész felirata.")
                    }
                }
                ForEach(showsAll ? items[...] : items.prefix(limit)) { s in
                    Divider()
                    SubtitleRow(center: center, subtitle: s, translates: translates && s.isTranslatable).padding(.vertical, 7)
                }
                if items.count > limit {
                    Divider()
                    Button(showsAll ? "Kevesebb" : "Mind a \(items.count) megjelenítése") { showsAll.toggle() }.buttonStyle(.link).padding(.top, 6)
                }
            }
        }
    }

    private func note(_ s: String) -> some View { Text(s).foregroundStyle(.secondary).padding(.bottom, 4) }

    private var translates: Bool { language == .english && center.offersTranslation(id) }

    private var quotaText: String? {
        guard let left = center.quota.remaining else { return nil }
        guard left > 0 else { return SubDLError.translationQuota.localizedDescription }
        return "Ebben a hónapban még \(left) fordítás maradt"
    }
}

private struct SubtitleRow: View {
    @ObservedObject var center: SubtitleCenter
    @Environment(\.rowScale) private var scale
    let subtitle: Subtitle
    let translates: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5 * scale) {
            Text(subtitle.name).font(.system(size: 12 * scale, weight: .medium)).fixedSize(horizontal: false, vertical: true)
            FlowLayout(spacing: 8, lineSpacing: 5) {
                if subtitle.isGood {
                    tag("Jól illik", "checkmark.circle.fill", .green, "A kiadás neve alapján ehhez a torrenthez készült, vagy azonos forrásból való")
                }
                if subtitle.hearingImpaired { tag("Hallássérülteknek", "ear", .orange, "A hangokat is leírja") }
                if subtitle.fullSeason { tag("Teljes évad", "square.stack", .blue, "Egyszerre több rész feliratát menti") }
                download
                if translates || job != nil { translation }
            }
            if case .failed(let text)? = center.files[subtitle.id] { Text(text).foregroundStyle(.red) }
            switch job {
            case .failed(let text)?: Text(text).foregroundStyle(.red)
            case .paused(let text)?: Text(text).foregroundStyle(.secondary)
            default: EmptyView()
            }
        }
        .font(.system(size: 11 * scale)).controlSize(scale > 1.3 ? .regular : .small)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var job: SubtitleCenter.JobState? { center.jobs[subtitle.id] }

    @ViewBuilder private var download: some View {
        switch center.files[subtitle.id] {
        case .working?: busy("Letöltés…")
        case .saved(let urls)?: saved("Letöltve", urls)
        default: Button { center.download(subtitle) } label: { Label("Letöltés", systemImage: "arrow.down.to.line") }
        }
    }

    @ViewBuilder private var translation: some View {
        switch job {
        case .starting?: busy("Fordítás indítása…")
        case .running(let percent)?: busy(percent.map { "Fordítás: \($0)%" } ?? "Fordítás folyamatban…")
        case .paused?: Button("Fordítás folytatása") { center.resume(subtitle) }.disabled(!center.hasKey)
        case .saved(let urls)?: saved("Magyarra fordítva", urls)
        case .failed?, nil:
            if translates {
                Button { center.translate(subtitle) } label: { Label("Fordítás magyarra", systemImage: "character.bubble") }
                    .disabled(center.quota.remaining == 0 || center.isTranslating)
                    .help(center.isTranslating ? "Egyszerre egy fordítás futhat; várd meg az előzőt" : "Gépi fordítás a SubDL-en; egyet levon a havi keretből")
            }
        }
    }

    private func busy(_ text: String) -> some View {
        HStack(spacing: 5) { ProgressView().controlSize(.mini); Text(text).foregroundStyle(.secondary) }
    }

    private func saved(_ text: String, _ urls: [URL]) -> some View {
        HStack(spacing: 8) {
            Label(urls.count > 1 ? "\(text), \(urls.count) fájl" : text, systemImage: "checkmark").foregroundStyle(.green)
            Button("Megjelenítés a Finderben") { NSWorkspace.shared.activateFileViewerSelecting(urls) }
        }
    }

    private func tag(_ text: String, _ icon: String, _ color: Color, _ help: String) -> some View {
        Label(text, systemImage: icon).foregroundStyle(color).labelStyle(.titleAndIcon).help(help)
    }
}
