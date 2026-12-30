import NCoreKit
import SwiftUI

/// Honnan jöhet egy kép; a lista elejéről az első sikeres látszik.
enum ImageSource: Hashable {
    case url(URL)
    case tmdb(imdbID: String)
    case tmdbTitle(TMDB.TitleSearch)
    case poster(String)
}

struct RemoteImage: View {
    private struct Request: Hashable {
        var sources: [ImageSource]
        var revision: Int
        var attempt: Int
        var pixels: Int
    }

    @Environment(\.displayScale) private var displayScale
    let sources: [ImageSource]
    /// A megjelenített hosszabbik oldal pontban; ekkorára kicsinyítve kerül a memóriába.
    let edge: CGFloat
    var revision = 0
    /// Betöltött képre kattintva ez nyílik meg; sikertelen képnél a kattintás újratölt.
    var link: URL?
    @State private var image: CGImage?
    /// A látható kép címe, hogy visszagörgetéskor a memóriából azonnal meglegyen.
    @State private var loadedURL: URL?
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        ZStack {
            Rectangle().fill(.quaternary)
            if !sources.isEmpty, let image = image ?? loadedURL.flatMap(Services.images.memory.any) {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
                if let link { Link(destination: link) { Color.clear.contentShape(Rectangle()) }.accessibilityLabel("Kép megnyitása") }
            } else if failed {
                Button { attempt += 1; failed = false } label: {
                    Image(systemName: "arrow.clockwise").foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("A kép nem töltődött be. Kattints az újratöltéshez.")
                .accessibilityLabel("Kép újratöltése")
            } else {
                Image(systemName: "photo").foregroundStyle(.tertiary)
            }
        }
        .task(id: Request(sources: sources, revision: revision, attempt: attempt, pixels: pixels)) { await load() }
        // A képernyőn kívüli képeket csak a korlátos gyorsítótár tartja meg.
        .onDisappear { image = nil }
    }

    private var pixels: Int { ImageLoader.bucket(edge * displayScale) }

    private func load() async {
        guard !sources.isEmpty else { image = nil; loadedURL = nil; failed = false; return }
        // Nagyítás közben a meglévő kép marad; új méret csak akkor készül, ha a csúszka megállt.
        if image != nil {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
        }
        var anyFailed = false
        for source in sources {
            var urls: [URL] = []
            switch source {
            case .url(let u): urls = [u]
            case .poster(let p): urls = TMDB.posterURLs(p, pixels: pixels)
            case .tmdb(let id): urls = (try? await Services.tmdb.info(imdbID: id).posterURLs(pixels: pixels)) ?? []
            case .tmdbTitle(let s): urls = (try? await Services.tmdb.info(search: s).posterURLs(pixels: pixels)) ?? []
            }
            for url in urls {
                guard !Task.isCancelled else { return }
                do {
                    let loaded: CGImage
                    if let hit = Services.images.memory.image(url, pixels: pixels) {
                        loaded = hit
                    } else {
                        loaded = try await Services.images.image(url, pixels: pixels, retryFailed: attempt > 0)
                    }
                    guard !Task.isCancelled else { return }
                    image = loaded
                    loadedURL = url
                    return
                } catch { anyFailed = true }
            }
            guard !Task.isCancelled else { return }
        }
        failed = anyFailed
    }
}

/// Egy torrent borítója, a beállítás szerint TMDB-tartalékkal.
struct CoverView: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage(SettingsKey.coverMode) private var mode = TMDB.CoverMode.missing
    let torrent: Torrent
    var url: URL?
    let height: CGFloat

    var body: some View {
        RemoteImage(sources: sources, edge: height, revision: model.tmdbRevision)
    }

    private var sources: [ImageSource] {
        // Kikapcsolt képnél semmit nem tölt le, a TMDB-ről sem.
        guard model.applied.showsImage(torrent.type) else { return [] }
        let own = [url, torrent.coverURL].compactMap { $0 }.prefix(1).map(ImageSource.url)
        guard mode != .off, model.hasTMDBKey, torrent.isVideo else { return own }
        let tmdb = model.imdbID(torrent).map { ImageSource.tmdb(imdbID: $0) } ?? TMDB.TitleSearch(torrent).map(ImageSource.tmdbTitle)
        return mode == .always ? [tmdb].compactMap { $0 } + own : own + [tmdb].compactMap { $0 }
    }
}
