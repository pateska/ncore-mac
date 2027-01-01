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
    @AppStorage(SettingsKey.showInfo) private var showInfo = true
    @Environment(\.rowScale) private var scale
    @Environment(\.loadDelay) private var delay
    let torrent: Torrent
    let inline: Bool
    var offersReleases = true
    /// Ami a lap tetején már látszik, azt itt nem ismétli meg.
    var shown: TileInfo.Description?
    @State private var showNFO = false

    var body: some View {
        let details = model.details[torrent.id]
        // Betöltés közben már az adatlap helyével számol, hogy a tartalom ne ugorjon.
        let table = showInfo && (details.map { !$0.info.isEmpty } ?? (torrent.isVideo && model.detailErrors[torrent.id] == nil))
        VStack(alignment: .leading, spacing: 18) {
            if table { heading(details) }
            InfoLayout(rows: table ? details?.info.count ?? 0 : 0, coverRows: details.map { InfoLayout.coverRows($0.info) } ?? 0,
                       hasCover: model.applied.showsImage(torrent.type), minimum: inline ? 190 : 250, scale: scale) {
                if model.applied.showsImage(torrent.type) {
                    GeometryReader { geo in
                        CoverView(torrent: torrent, url: details?.coverURL, height: geo.size.height).frame(width: geo.size.width, height: geo.size.height)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                if !table {
                    VStack(alignment: .leading, spacing: 12) {
                        heading(details)
                        if let details { descriptions(details) } else { pending }
                    }
                } else if let details {
                    ForEach(Array(details.info.enumerated()), id: \.offset) { _, r in
                        Text(r.label).foregroundStyle(.secondary)
                        InfoValue(row: r)
                    }
                } else { pending }
            }
            if let d = details {
                if table { descriptions(d) }
                loaded(d)
            }
        }
        .font(.system(size: 13 * scale))
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
        .task {
            try? await Task.sleep(for: delay)
            if !Task.isCancelled { model.loadDetails(torrent.id) }
        }
        // A leírás csak a részletek megnyitásakor töltődik, a borítóval közös kéréssel.
        .task(id: "\(tmdbOverview)|\(model.tmdbRevision)|\(model.imdbID(torrent) ?? "")") {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            if tmdbOverview { await model.loadOverview(torrent) }
            await model.loadTrailer(torrent)
        }
        .sheet(isPresented: $showNFO) { NFOView(torrent: torrent) }
    }

    /// Cím, pontszám és nagy gombok; lenyitva a sor már mutatja ezeket.
    @ViewBuilder private func heading(_ details: TorrentDetails?) -> some View {
        let infoTitle = details?.infoTitle ?? ""
        if !inline || offersReleases || !infoTitle.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                header
                if !infoTitle.isEmpty { Text(infoTitle).foregroundStyle(.secondary) }
                if !inline {
                    if let score = model.score(torrent) { ScoreView(score: score) }
                    FlowLayout(spacing: 8) {
                        Button { model.download(torrent) } label: {
                            Label("Megnyitás a qBittorrentben", systemImage: "arrow.down.circle.fill")
                        }
                        .buttonStyle(.borderedProminent).keyboardShortcut("d")
                        FavouriteButton(torrent: torrent, titled: true)
                    }
                    .padding(.top, 2)
                }
            }
        }
    }

    /// Ami a részletek helyén látszik, amíg nincsenek meg.
    @ViewBuilder private var pending: some View {
        if let error = model.detailErrors[torrent.id] {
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

    @ViewBuilder private func descriptions(_ d: TorrentDetails) -> some View {
        if tmdbOverview, shown?.isTMDB != true, torrent.isVideo, let id = model.imdbID(torrent), let text = model.overviews[id] {
            VStack(alignment: .leading, spacing: 4) {
                Text(text)
                Text("Leírás: TMDB").font(.system(size: 10 * scale)).foregroundStyle(.secondary)
            }
        }
        if !d.description.isEmpty, shown?.text != d.description.trimmingCharacters(in: .whitespacesAndNewlines) { Text(d.description) }
    }

    @ViewBuilder private func loaded(_ d: TorrentDetails) -> some View {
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
        if d.hasNFO || releaseSearch != nil || similarID != nil || subtitleQuery != nil || seenButton != nil {
            FlowLayout(spacing: 8) {
                seenButton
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
        if let q = subtitleQuery { SubtitleSection(center: model.subtitles, id: torrent.id, query: q) }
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

    private var seenButton: SeenButton? { SeenButton(torrent, imdbID: model.imdbID(torrent)) }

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
                    InfoValue(row: r)
                }
            }
        }
    }
}

private struct InfoValue: View {
    let row: InfoRow
    var body: some View { if let url = row.url { Link(destination: url) { Text(row.value).multilineTextAlignment(.leading) } } else { Text(row.value) } }
}

/// Borító, mellette a film adatlapja. A borító olyan magas, mint a táblázat az „Egyéb link” soráig,
/// de keskeny helyen kisebb, nagyon keskenyen pedig a szöveg fölé kerül. Sorok nélkül egyetlen elem van mellette.
struct InfoLayout: Layout {
    let rows: Int
    /// Ennyi sor magasságát követi a borító.
    let coverRows: Int
    let hasCover: Bool
    let minimum: CGFloat
    let scale: CGFloat
    private let gap: CGFloat = 16, columnGap: CGFloat = 14, rowGap: CGFloat = 6

    static func coverRows(_ info: [InfoRow]) -> Int {
        (info.lastIndex { $0.label.localizedCaseInsensitiveContains("egyéb link") } ?? info.count - 1) + 1
    }

    struct Plan { var width: CGFloat = -1; var stacked = false; var cover = CGSize.zero; var label: CGFloat = 0; var heights: [CGFloat] = []; var size = CGSize.zero }
    func makeCache(subviews: Subviews) -> Plan { Plan() }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Plan) -> CGSize {
        update(&cache, subviews, proposal.replacingUnspecifiedDimensions(by: CGSize(width: 600, height: 0)).width)
        return cache.size
    }

    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Plan) {
        update(&cache, subviews, b.width)
        let p = cache
        if hasCover, !subviews.isEmpty { subviews[0].place(at: b.origin, proposal: ProposedViewSize(p.cover)) }
        let x = b.minX + (hasCover && !p.stacked ? p.cover.width + gap : 0), top = b.minY + (p.stacked ? p.cover.height + gap : 0), cells = subviews.dropFirst(hasCover ? 1 : 0).map { $0 }
        guard rows > 0, cells.count == 2 * rows else {
            for c in cells { c.place(at: CGPoint(x: x, y: top), proposal: ProposedViewSize(width: b.maxX - x, height: nil)) }
            return
        }
        var y = top
        for (i, h) in p.heights.enumerated() {
            let at = 2 * i, value = x + p.label + columnGap
            cells[at].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: p.label, height: nil))
            cells[at + 1].place(at: CGPoint(x: value, y: y), proposal: ProposedViewSize(width: max(b.maxX - value, 1), height: nil))
            y += h + rowGap
        }
    }

    private func update(_ p: inout Plan, _ subviews: Subviews, _ width: CGFloat) {
        guard p.width != width else { return }
        let cells = subviews.dropFirst(hasCover ? 1 : 0).map { $0 }, table = rows > 0 && cells.count == 2 * rows
        p = Plan(width: width)
        if table { p.label = min((0..<rows).map { cells[2 * $0].sizeThatFits(.unspecified).width }.max() ?? 0, width * 0.4) }
        let label = p.label, text = (table ? label + columnGap : 0) + 150 * scale + gap, stacked = hasCover && width < text + 90
        p.stacked = stacked
        func heights(_ cover: CGFloat) -> [CGFloat] {
            let free = max(width - (hasCover && !stacked ? cover + gap : 0), 1)
            guard table else { return cells.map { $0.sizeThatFits(ProposedViewSize(width: free, height: nil)).height } }
            let value = ProposedViewSize(width: max(free - label - columnGap, 1), height: nil)
            return (0..<rows).map { max(cells[2 * $0].sizeThatFits(ProposedViewSize(width: label, height: nil)).height, cells[2 * $0 + 1].sizeThatFits(value).height) }
        }
        if hasCover {
            p.cover = Self.cover(width: width, minimum: minimum, text: stacked ? 0 : text) { w in
                table && !stacked ? heights(w).prefix(coverRows).reduce(0) { $0 + $1 + rowGap } - rowGap : 0
            }
        }
        p.heights = heights(p.cover.width)
        let total = table ? p.heights.reduce(0) { $0 + $1 + rowGap } - rowGap : p.heights.max() ?? 0
        p.size = CGSize(width: width, height: stacked ? p.cover.height + gap + total : max(total, p.cover.height))
    }

    /// 2:3 arányú borító. Szélesebb borító mellett a szöveg keskenyebb, így a táblázat is magasabb, ezért közelítéssel számol.
    static func cover(width: CGFloat, minimum: CGFloat, text: CGFloat, table: (CGFloat) -> CGFloat) -> CGSize {
        let limit = max(min(width * 0.4, width - text), min(80, width * 0.3)) * 1.5
        var h = min(minimum, limit)
        for _ in 0..<8 {
            let next = min(max(table(h / 1.5), h), limit)
            if next - h < 1 { break }
            h = next
        }
        return CGSize(width: (h / 1.5).rounded(.down), height: h.rounded(.down))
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
