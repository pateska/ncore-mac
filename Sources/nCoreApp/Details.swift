import AppKit
import NCoreKit
import SwiftUI

struct DetailView: View {
    let torrent: Torrent

    var body: some View {
        ScrollView { DetailBody(torrent: torrent, inline: false).padding(20) }
    }
}

/// A részletek tartalma saját függőleges görgetés nélkül, hogy a listában is elférjen.
struct DetailBody: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage(SettingsKey.hungarianTitles) private var hungarianTitles = true
    @AppStorage(SettingsKey.tmdbOverview) private var tmdbOverview = true
    @Environment(\.rowScale) private var scale
    let torrent: Torrent
    let inline: Bool
    var offersReleases = true
    /// Ami a lap tetején már látszik, azt itt nem ismétli meg.
    var shown: TileInfo.Description?
    @State private var showNFO = false

    var body: some View {
        let details = model.details[torrent.id]
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 16) {
                if model.applied.showsImage(torrent.type) {
                    CoverView(torrent: torrent, url: details?.coverURL, height: inline ? 190 : 250)
                        .frame(width: inline ? 130 : 170, height: inline ? 190 : 250)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                VStack(alignment: .leading, spacing: 8) {
                    header
                    if let d = details, !d.infoTitle.isEmpty { Text(d.infoTitle).foregroundStyle(.secondary) }
                    if inline, let d = details { rows(d.info) }
                    if !inline, let score = model.score(torrent) { ScoreView(score: score) }
                }
            }
            if !inline {
                FlowLayout(spacing: 8) {
                    Button { model.download(torrent) } label: {
                        Label("Megnyitás a qBittorrentben", systemImage: "arrow.down.circle.fill")
                    }
                    .buttonStyle(.borderedProminent).keyboardShortcut("d")
                    FavouriteButton(torrent: torrent, titled: true)
                }
            }
            if let d = details {
                loaded(d)
            } else if let error = model.detailErrors[torrent.id] {
                FlowLayout(spacing: 8) {
                    Text(error.message).foregroundStyle(.red)
                    if error.signedOut { Button("Bejelentkezés") { model.login() } }
                    if error.missing, model.favourites.contains(torrent.id) {
                        Button("Eltávolítás a kedvencekből") { model.toggleFavourite(torrent) }
                    }
                    Button("Újra") { model.loadDetails(torrent.id) }
                }
            } else {
                ProgressView()
            }
        }
        .font(.system(size: 13 * scale))
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { model.loadDetails(torrent.id) }
        // A leírás csak a részletek megnyitásakor töltődik, a borítóval közös kéréssel.
        .task(id: "\(tmdbOverview)|\(model.tmdbRevision)|\(model.imdbID(torrent) ?? "")") {
            if tmdbOverview { await model.loadOverview(torrent) }
            await model.loadTrailer(torrent)
        }
        .sheet(isPresented: $showNFO) { NFOView(torrent: torrent) }
    }

    @ViewBuilder private func loaded(_ d: TorrentDetails) -> some View {
        if !inline { rows(d.info) }
        if tmdbOverview, shown?.isTMDB != true, torrent.isVideo, let id = model.imdbID(torrent), let text = model.overviews[id] {
            VStack(alignment: .leading, spacing: 4) {
                Text(text)
                Text("Leírás: TMDB").font(.system(size: 10 * scale)).foregroundStyle(.secondary)
            }
        }
        if !d.description.isEmpty, shown?.text != d.description.trimmingCharacters(in: .whitespacesAndNewlines) { Text(d.description) }
        if !d.screenshots.isEmpty {
            ScrollView(.horizontal) {
                HStack {
                    ForEach(d.screenshots, id: \.self) { url in
                        RemoteImage(sources: [.url(url)], edge: 260, link: url).frame(width: 260, height: 150)
                    }
                }
            }
        }
        Divider()
        rows(d.stats)
        if d.hasNFO || releaseSearch != nil || similarID != nil || subtitleQuery != nil {
            FlowLayout(spacing: 8) {
                if let url = similarID.flatMap({ model.trailers[$0] }) { TrailerButton(url: url) }
                if let search = releaseSearch, model.releases[releasesID] == nil {
                    Button { model.loadReleases(releasesID, [search]) } label: { Label("További kiadások", systemImage: "square.stack") }
                }
                if let id = similarID, model.similar[id] == nil {
                    Button { model.loadSimilar(id) } label: { Label(similarTitle, systemImage: "film.stack") }
                }
                if let q = subtitleQuery { SubtitleButton(center: model.subtitles, torrent: torrent, query: q) }
                if d.hasNFO { Button { showNFO = true } label: { Label("NFO", systemImage: "doc.plaintext") } }
            }
        }
        if let q = subtitleQuery { SubtitleSection(center: model.subtitles, torrent: torrent, query: q) }
        if let id = similarID, let similar = model.similar[id] {
            VStack(alignment: .leading, spacing: 8) {
                Text(similarTitle).font(.system(size: 13 * scale, weight: .semibold))
                SimilarRow(state: similar) { model.loadSimilar(id) }
            }
        }
        if let search = releaseSearch, model.releases[releasesID] != nil {
            VStack(alignment: .leading, spacing: 4) {
                Text("További kiadások").font(.system(size: 13 * scale, weight: .semibold))
                ReleaseList(id: releasesID, searches: [search], excluding: torrent.id)
            }
        }
    }

    private var similarTitle: String { torrent.isSeries ? "Hasonló sorozatok" : "Hasonló filmek" }

    /// Csak filmhez és sorozathoz, IMDb-azonosítóval és TMDB-kulccsal.
    private var similarID: String? { torrent.isVideo && model.hasTMDBKey ? model.imdbID(torrent) : nil }

    private var subtitleQuery: SubtitleQuery? { SubtitleQuery(torrent, imdbID: model.imdbID(torrent)) }

    private var releasesID: String { "torrent:\(torrent.id)" }

    private var releaseSearch: ReleaseSearch? {
        offersReleases ? ReleaseSearch(for: torrent, imdbID: model.imdbID(torrent)) : nil
    }

    /// A teljes release név mindkét módban látszik.
    @ViewBuilder private var header: some View {
        if inline {
            if offersReleases { ReleaseName(torrent: torrent) }
        } else if hungarianTitles {
            // Itt a cím sosem csonkul, ezért az év együtt tördelhető vele.
            if let year = torrent.releaseYear {
                Text("\(torrent.readableTitle) \(Text(verbatim: "(\(year))").foregroundStyle(.secondary))").font(.system(size: 17 * scale, weight: .bold))
            } else {
                Text(torrent.readableTitle).font(.system(size: 17 * scale, weight: .bold))
            }
            if let other = torrent.otherTitle { Text(other).foregroundStyle(.secondary) }
            if ![torrent.readableTitle, "\(torrent.readableTitle) (\(torrent.releaseYear ?? 0))"].contains(torrent.title) {
                ReleaseName(torrent: torrent)
            }
            if !torrent.badges.isEmpty { BadgeRow(badges: torrent.badges) }
        } else {
            ReleaseName(torrent: torrent)
        }
    }

    private func rows(_ rows: [InfoRow]) -> some View {
        Grid(alignment: .topLeading, horizontalSpacing: 14, verticalSpacing: 6) {
            ForEach(rows, id: \.self) { r in
                GridRow {
                    Text(r.label).foregroundStyle(.secondary)
                    if let url = r.url { Link(r.value, destination: url) } else { Text(r.value) }
                }
            }
        }
    }
}

struct NFOView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.rowScale) private var scale
    let torrent: Torrent
    @State var text: String?
    @State private var error: String?
    @State private var attempt = 0

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("NFO").font(.headline)
                Text(torrent.title).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Spacer()
                ZoomSlider(grid: false)
                Button("Másolás") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text ?? "", forType: .string)
                }
                .disabled(text == nil)
                Button("Bezárás") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding()
            Divider()
            if let text {
                ScrollView([.horizontal, .vertical]) {
                    Text(text).font(.system(size: 12 * scale, design: .monospaced)).textSelection(.enabled)
                        .fixedSize().padding()
                }
                .defaultScrollAnchor(.topLeading)
            } else if let error {
                ContentUnavailableView {
                    Label("Az NFO nem tölthető be", systemImage: "exclamationmark.triangle")
                } description: { Text(error) } actions: { Button("Újra") { self.error = nil; attempt += 1 } }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: 780, height: 600)
        .task(id: attempt) {
            guard text == nil else { return }
            do { text = try await model.nfo(torrent.id) } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }
}
