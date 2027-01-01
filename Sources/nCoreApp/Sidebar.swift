import NCoreKit
import SwiftUI

/// Az alapállapottól eltérően nyitott vagy csukott csoportok; az app megjegyzi.
struct SidebarGroups: RawRepresentable, Equatable {
    private var changed: Set<String> = []
    init() {}
    init?(rawValue: String) { changed = Set(rawValue.split(separator: "|").map(String.init)) }
    var rawValue: String { changed.sorted().joined(separator: "|") }

    /// A fő csoportok alapból nyitva, az nCore kategóriái csukva vannak.
    static let open: Set<String> = ["ncore", "tmdb", "feliratok"]
    subscript(id: String) -> Bool {
        get { Self.open.contains(id) != changed.contains(id) }
        set { if newValue == Self.open.contains(id) { changed.remove(id) } else { changed.insert(id) } }
    }
}

struct Sidebar: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage(SettingsKey.sidebarGroups) private var groups = SidebarGroups()

    var body: some View {
        // A gomb a lista alatt van, nem benne, ezért nem gördül el.
        VStack(spacing: 0) {
            List(selection: $model.sidebar) {
                AccountRow(center: model.account)
                Section("nCore", isExpanded: $groups["ncore"]) {
                    Text(Category.all.name).tag(Category.all.id)
                    ForEach(model.applied.visibleGroups, id: \.group.id) { item in
                        DisclosureGroup(isExpanded: $groups["kat:\(item.group.name)"]) {
                            ForEach(item.children) { Text($0.name).tag($0.id) }
                        } label: {
                            Text(item.group.name).tag(item.group.id)
                        }
                    }
                }
                Section {
                    Label("Kedvencek", systemImage: "star").tag(AppModel.favouritesID)
                    Label("Folytatás", systemImage: "play.circle").tag(AppModel.upNextID)
                }
                Section("TMDB", isExpanded: $groups["tmdb"]) {
                    Label("Népszerű most", systemImage: "flame").tag(AppModel.popularID)
                    Label("Hamarosan", systemImage: "calendar").tag(AppModel.upcomingID)
                    Label("Felfedezés", systemImage: "safari").tag(AppModel.discoverID)
                }
                Section("Feliratok", isExpanded: $groups["feliratok"]) {
                    Label("SubDL-kereső", systemImage: "captions.bubble").tag(AppModel.subtitlesID)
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
    }
}

/// Belépve a hit'n'run listát nyitja meg, kilépve a bejelentkezést.
private struct AccountRow: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var center: AccountCenter

    var body: some View {
        if center.state == .signedOut {
            Button { model.login() } label: { AccountCard(center: center) }.buttonStyle(.plain).selectionDisabled()
        } else {
            AccountCard(center: center).tag(AppModel.accountID)
        }
    }
}

/// A TMDB címkeresője az eszköztárban; gépelés közben is keres, rövid szünet után.
struct DiscoverSearchBox: View {
    @ObservedObject var center: DiscoverCenter
    let width: CGFloat
    let focus: Int

    var body: some View {
        SearchBox(text: $center.text, prompt: center.filter.series ? "Sorozat címe a TMDB-n" : "Film címe a TMDB-n", width: width, focus: focus) {} clear: { center.text = "" }
    }
}

struct SubtitleSearchBox: View {
    @ObservedObject var finder: SubtitleFinder
    let width: CGFloat
    let focus: Int

    var body: some View {
        SearchBox(text: $finder.text, prompt: "Film vagy sorozat címe a SubDL-en", width: width, focus: focus) { finder.submit() } clear: { finder.text = "" }
    }
}
