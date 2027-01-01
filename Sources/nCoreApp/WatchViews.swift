import AppKit
import NCoreKit
import SwiftUI
import UniformTypeIdentifiers

/// Pipa a már megnézetten; ha nem volt meg, vagy a pipák ki vannak kapcsolva, nem foglal helyet.
struct SeenMark: View {
    enum Subject: Equatable { case torrents([Torrent]), film(TMDB.Film), episode(MediaIDs, Episode) }
    @EnvironmentObject private var model: AppModel
    let subject: Subject
    var onCover = false

    var body: some View { Content(center: model.watch, subject: subject, onCover: onCover) }

    private struct Content: View {
        @EnvironmentObject private var model: AppModel
        @ObservedObject var center: WatchCenter
        @AppStorage(SettingsKey.showWatched) private var shows = true
        let subject: Subject
        let onCover: Bool

        var body: some View {
            if shows {
                if isSeen {
                    Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.palette).foregroundStyle(.white, Color.accentColor)
                        .shadow(color: onCover ? .black.opacity(0.5) : .clear, radius: 2)
                        .padding(onCover ? 8 : 0).help("Már láttad").accessibilityLabel("Már láttad")
                } else if case .torrents(let all) = subject, all.contains(where: { center.needsSeason($0, imdbID: model.imdbID($0)) }) {
                    // Évadcsomagnál a részek számát is tudni kell.
                    Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
                        .task(id: center.revision) { for t in all { center.prepare(t, imdbID: model.imdbID(t)) } }
                }
            }
        }

        private var isSeen: Bool {
            switch subject {
            case .torrents(let all): all.allSatisfy { center.isSeen($0, imdbID: model.imdbID($0)) }
            case .film(let f): center.isSeen(f)
            case .episode(let ids, let e): center.store.isSeen(ids, e)
            }
        }
    }
}

/// Helyi jelölés filmhez vagy felismert részhez, visszavonható.
struct SeenButton: View {
    @EnvironmentObject private var model: AppModel
    let ids: MediaIDs
    var episodes: [Episode] = []

    init(ids: MediaIDs, episodes: [Episode] = []) { (self.ids, self.episodes) = (ids, episodes) }
    /// nil évadcsomagnál és minden másnál, ami nem film vagy rész.
    init?(_ t: Torrent, imdbID: String?) {
        guard MediaIDs(t, imdbID: imdbID).isKnown else { return nil }
        switch WatchTarget(t) {
        case .film?: self.init(ids: MediaIDs(t, imdbID: imdbID))
        case .episodes(let e)?: self.init(ids: MediaIDs(t, imdbID: imdbID), episodes: e)
        case .seasons?, nil: return nil
        }
    }

    var body: some View { Content(center: model.watch, ids: ids, episodes: episodes) }

    private struct Content: View {
        @EnvironmentObject private var model: AppModel
        @ObservedObject var center: WatchCenter
        let ids: MediaIDs
        let episodes: [Episode]

        var body: some View {
            let seen = episodes.isEmpty ? center.store.isSeen(ids, nil) : episodes.allSatisfy { center.store.isSeen(ids, $0) }
            Button { if let text = center.setSeen(!seen, ids, episodes) { model.notice = text } } label: {
                Label(seen ? "Láttad" : "Megnéztem", systemImage: seen ? "checkmark.circle.fill" : "checkmark.circle")
            }
            .help(seen ? "Kattints, ha mégsem láttad" : "Megjelölés megnézettként, csak ebben az appban")
        }
    }
}

/// A sorozatok következő részei. Csak megnyitáskor tölt.
struct UpNextView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var center: WatchCenter

    var body: some View {
        content.frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottomTrailing) { if !center.hidden.isEmpty { hiddenMenu.padding(14) } }
            .task(id: "\(center.revision)|\(center.syncs)|\(model.hasTMDBKey)") { center.loadUpNext() }
    }

    @ViewBuilder private var content: some View {
        if !center.hasSource {
            ContentUnavailableView {
                Label("Itt folytathatod a sorozataidat", systemImage: "play.circle")
            } description: {
                Text("Csatlakoztasd a Jellyfint, vagy importáld a Trakt-előzményedet a Beállítások Megnézettek lapján.")
            } actions: { SettingsLink { Text("Beállítások megnyitása") } }
        } else if center.upNext.isEmpty, center.coming.isEmpty {
            if center.upNextLoading || !center.upNextLoaded { ProgressView() } else if let error = center.upNextError {
                ContentUnavailableView {
                    Label("A lista most nem tölthető be", systemImage: "exclamationmark.triangle")
                } description: { Text(error) } actions: { Button("Újra") { center.loadUpNext() } }
            } else {
                ContentUnavailableView {
                    Label("Nincs következő rész", systemImage: "checkmark.circle")
                } description: {
                    Text(center.notes.isEmpty ? "Mindent megnéztél, ami eddig megjelent." : center.notes.joined(separator: "\n\n"))
                } actions: { if center.upNextHasMore { Button("Továbbiak keresése") { center.loadMoreUpNext() } } }
            }
        } else {
            CoverGrid { width in
                GridSection(items: center.upNext) { UpNextTile(item: $0, width: width) }
                if !center.coming.isEmpty {
                    GridSection(items: center.coming, header: SectionHeading(title: "Hamarosan folytatódik", note: nil, grid: true)) { UpNextTile(item: $0, width: width) }
                }
            } footer: {
                if !center.upNextLoading, !center.notes.isEmpty {
                    VStack(alignment: .leading, spacing: 8) { ForEach(center.notes, id: \.self) { Text($0) } }
                        .foregroundStyle(.secondary).frame(maxWidth: 640, alignment: .leading).padding()
                }
                if center.upNextLoading { ProgressView().padding() } else if let error = center.upNextError {
                    HStack { Text(error).foregroundStyle(.secondary); Button("Újra") { center.loadUpNext() } }.padding()
                } else if center.upNextHasMore { Button("Továbbiak") { center.loadMoreUpNext() }.padding() }
            }
        }
    }

    private var hiddenMenu: some View {
        Menu("Elrejtett sorozatok (\(center.hidden.count))") {
            ForEach(center.hidden, id: \.ids.title) { s in
                Button("\(s.ids.title) visszaállítása") { if let text = center.hide(false, s.ids) { model.notice = text } }
            }
        }
        .fixedSize()
    }
}

private struct UpNextTile: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.detailPlace) private var place
    let item: UpNext
    let width: CGFloat

    var body: some View {
        let page = ReleasePage(source: .episode(item))
        CoverTile(title: item.title, width: width, scale: coverTextScale(width), isOpen: place == .popup ? nil : model.gridPage?.id == page.id) {
            model.open(page, in: place)
        } cover: {
            FilmCover(film: item.searchFilm, height: width * 1.5)
        } info: {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.status).fontWeight(.medium)
                if !item.name.isEmpty { Text(item.name).foregroundStyle(.secondary) }
            }
        }
        .contextMenu {
            if item.isOut { Button("Megnéztem ezt a részt") { if let text = model.watch.setSeen(true, item.ids, [item.episode]) { model.notice = text } } }
            Button("Elrejtés a Folytatásból") { model.notice = model.watch.hide(true, item.ids) ?? "\(item.title) elrejtve. A lap jobb alsó sarkában állítható vissza." }
        }
    }
}

// MARK: Beállítások

struct WatchSettings: View {
    @EnvironmentObject private var model: AppModel
    var body: some View { Content(center: model.watch) }

    private struct Content: View {
        @ObservedObject var center: WatchCenter
        @AppStorage(SettingsKey.showWatched) private var showWatched = true

        var body: some View {
            Form {
                Section {
                    Toggle(isOn: $showWatched) {
                        Text("Pipa a megnézetteken")
                        Text("A listában, a rácsban és a TMDB lapjain.")
                    }
                }
                JellyfinSection(center: center)
                TraktSection(center: center)
            }
            .settingsForm()
        }
    }
}

private struct JellyfinSection: View {
    @ObservedObject var center: WatchCenter
    @State private var address = ""
    @State private var user = ""
    @State private var password = ""
    @State private var asksDisconnect = false

    var body: some View {
        Section {
            switch center.login {
            case .checking?: HStack { ProgressView().controlSize(.small); Text("Csatlakozás…"); Spacer(); cancel }
            case .exposed(let a)?: exposed(a)
            case .code(let q)?: code(q)
            case .password?: passwordForm
            case nil: if let s = center.session { connected(s) } else { form }
            }
            if let error = center.loginError { Text(error).foregroundStyle(.red) }
        } header: { Text("Jellyfin") } footer: {
            Text("Az app csak olvas a Jellyfinből, semmit nem módosít benne. A belépési kulcs a macOS kulcskarikájában marad.").settingsNote()
        }
    }

    private var cancel: some View { Button("Mégse") { password = ""; center.cancelLogin() } }

    @ViewBuilder private var form: some View {
        HStack {
            TextField("Szerver címe", text: $address, prompt: Text(verbatim: "192.168.1.10:8096")).autocorrectionDisabled().onSubmit { center.connect(address) }
            Button("Csatlakozás") { center.connect(address) }.disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        Text("Ugyanazzal a Jellyfin-felhasználóval lépj be, amelyiket az Infuse is használja, különben a megnézettek nem egyeznek.").foregroundStyle(.secondary)
    }

    @ViewBuilder private func exposed(_ a: JellyfinAddress) -> some View {
        Label("Ez a cím nem helyi, és a kapcsolat nem titkosított (http). A belépési kulcsot útközben más is elolvashatja.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        HStack { Spacer(); cancel; Button("Csatlakozás mégis") { center.connect(a) } }
    }

    @ViewBuilder private func code(_ q: JellyfinClient.QuickConnect) -> some View {
        LabeledContent("Kód") {
            HStack {
                Text(q.code).font(.system(size: 24, weight: .bold, design: .monospaced)).textSelection(.enabled)
                Button("Másolás") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(q.code, forType: .string)
                }
            }
        }
        Text("Nyisd meg a Jellyfint, válaszd a profilodnál a Gyors csatlakozás (Quick Connect) menüpontot, és írd be ezt a kódot.").foregroundStyle(.secondary)
        HStack { ProgressView().controlSize(.small); Text("Várakozás a jóváhagyásra…").foregroundStyle(.secondary); Spacer(); cancel }
    }

    @ViewBuilder private var passwordForm: some View {
        Text("A gyors csatlakozás ki van kapcsolva a szerveren. A rendszergazda a Jellyfin Vezérlőpult > Általános lapján kapcsolhatja be. Addig a neveddel és a jelszavaddal is beléphetsz, a jelszót az app nem tárolja.").foregroundStyle(.secondary)
        TextField("Felhasználónév", text: $user)
        SecureField("Jelszó", text: $password).onSubmit(signIn)
        HStack { Spacer(); cancel; Button("Belépés", action: signIn).disabled(user.isEmpty) }
    }

    private func signIn() {
        center.signIn(user: user, password: password)
        password = ""
    }

    @ViewBuilder private func connected(_ s: JellyfinClient.Session) -> some View {
        LabeledContent {
            HStack {
                if center.needsReconnect {
                    Button("Újracsatlakozás") { center.connect(s.address.absoluteString) }
                } else {
                    if center.syncing { ProgressView().controlSize(.small) }
                    Button("Frissítés") { center.sync() }.disabled(center.syncing)
                }
                Button("Leválasztás") { asksDisconnect = true }
            }
        } label: {
            Text(s.userName.isEmpty ? s.serverName : "\(s.serverName) – \(s.userName)")
            if center.needsReconnect {
                Text("Újra csatlakozni kell.").foregroundStyle(.red)
            } else if let error = center.syncError {
                Text("\(error) A korábbi jelölések megmaradtak.")
            } else if let at = center.lastSync {
                let n = center.store.count(.jellyfin)
                Text("\(n.films) film és \(n.episodes) rész, frissítve: \(at.formatted(date: .omitted, time: .shortened))")
                if center.skipped > 0 { Text("\(center.skipped) megnézett elemet hiányos adat miatt nem tudtam beolvasni.") }
                if n.films + n.episodes == 0, center.skipped == 0 { Text("Ennél a felhasználónál a Jellyfin egyetlen megnézett filmet vagy részt sem tart nyilván. Ellenőrizd, hogy az Infuse is ezzel a felhasználóval van-e belépve.") }
            }
        }
        .confirmationDialog("Leválasztod a Jellyfint?", isPresented: $asksDisconnect) {
            Button("Leválasztás, a jelölések maradnak") { center.disconnect(removingMarks: false) }
            Button("Leválasztás és a belőle jött jelölések törlése", role: .destructive) { center.disconnect(removingMarks: true) }
            Button("Mégse", role: .cancel) {}
        } message: { Text("A Jellyfinben lévő adataid nem változnak.") }
    }
}

private struct TraktSection: View {
    @ObservedObject var center: WatchCenter
    @State private var found: TraktImport?
    @State private var asksImport = false
    @State private var asksRemove = false
    @State private var reading = false
    @State private var error: String?

    var body: some View {
        let n = center.store.count(.trakt)
        Section {
            HStack {
                Button("Trakt-előzmény importálása…", action: choose).disabled(reading)
                if reading { ProgressView().controlSize(.small) }
            }
            .confirmationDialog("Importálod ezt az előzményt?", isPresented: $asksImport, presenting: found) { i in
                Button("Importálás") { error = center.add(i) }
                Button("Mégse", role: .cancel) {}
            } message: { Text(Self.summary($0)) }
            if n.films + n.episodes > 0 {
                LabeledContent("Importálva: \(n.films) film és \(n.episodes) rész") { Button("Törlés") { asksRemove = true } }
                    .confirmationDialog("Törlöd az importált előzményt?", isPresented: $asksRemove) {
                        Button("Törlés", role: .destructive) { error = center.removeImport() }
                        Button("Mégse", role: .cancel) {}
                    } message: { Text("Ami a Jellyfinből jött, vagy te jelölted meg, az megmarad.") }
            }
            if let error { Text(error).foregroundStyle(.red) }
        } header: { Text("Trakt-előzmény") } footer: {
            Text("Egyszeri importálás. A Trakt oldalán, a beállítások Data részében kérd le az exportot, és itt válaszd ki a kapott zip fájlt. Az app nem lép be a Traktra, és nem küld oda semmit.").settingsNote()
        }
    }

    static func summary(_ i: TraktImport) -> String {
        var s = "\(i.films) film és \(i.episodes) rész, \(i.series) sorozatból."
        if let p = i.period { s += " \(Day(p.lowerBound).long) és \(Day(p.upperBound).long) között." }
        if !i.unreadable.isEmpty { s += " \(i.unreadable.count) fájlt nem sikerült beolvasni, ezek kimaradnak." }
        return s
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.zip, .json]
        panel.prompt = "Kiválasztás"
        panel.message = "A Trakt exportja: a zip fájl, vagy egy watched-history fájl belőle."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        (reading, error, found) = (true, nil, nil)
        Task {
            let result = await Task.detached { () -> Result<TraktImport, Error> in
                Result {
                    let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                    guard size <= TraktImport.fileLimit else { throw TraktImportError.tooLarge }
                    return try TraktImport(Data(contentsOf: url), name: url.lastPathComponent)
                }
            }.value
            reading = false
            switch result {
            case .success(let i): (found, asksImport) = (i, true)
            case .failure(let e): error = e.localizedDescription
            }
        }
    }
}
