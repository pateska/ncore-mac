import NCoreKit
import SwiftUI

/// Amit a borítórácsból megnyitott lap a kiadások fölött mutat.
struct TileInfo: Equatable {
    struct Description: Equatable { var text: String; var isTMDB: Bool }
    var loading = true
    /// A TMDB filmje; csak ezzel lehet a filmet menteni.
    var film: TMDB.Film?
    var description: Description?
    var trailer: URL?
    var failed = false
}

/// A lap adatainak beszerzése, csak megnyitáskor. A kiadások keresése ettől független.
@MainActor
struct TileLookup {
    /// Van-e TMDB-kulcs.
    var usesTMDB: Bool
    /// A Beállításokban kikapcsolható; ilyenkor az nCore leírása látszik.
    var showsTMDBText: Bool
    var details: (Torrent.ID) async -> TorrentDetails?
    var film: (String) async throws -> TMDB.Film?
    var season: (TMDB.Film, Int) async throws -> String?
    var overview: (TMDB.Film) async throws -> String?
    var trailer: (TMDB.Film) async -> URL?

    func load(_ tile: Tile, imdbID known: String?, update: (TileInfo) -> Void) async {
        var info = TileInfo(), tmdbFailed = false
        // Zene, játék, könyv, program és XXX sosem kerül a TMDB-hez.
        if usesTMDB, tile.first.isVideo {
            var id = known
            if id == nil { id = await details(tile.first.id)?.imdbID }
            guard !Task.isCancelled else { return }
            if let id {
                do {
                    info.film = try await film(id)
                    guard !Task.isCancelled else { return }
                    update(info)
                    if showsTMDBText, let film = info.film, let text = try await text(film, tile.first.seasons) {
                        info.description = .init(text: text, isTMDB: true)
                    }
                } catch { tmdbFailed = true }
            }
        }
        if info.description == nil {
            let page = await details(tile.first.id)
            let text = page?.description.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !text.isEmpty { info.description = .init(text: text, isTMDB: false) } else { info.failed = tmdbFailed || page == nil }
        }
        guard !Task.isCancelled else { return }
        info.loading = false
        update(info)
        // A leírás nem vár az előzetesre.
        if let film = info.film, let url = await trailer(film), !Task.isCancelled {
            info.trailer = url
            update(info)
        }
    }

    /// Egy évadnál előbb az évad leírása; ha az nincs vagy nem jön meg, a sorozaté.
    private func text(_ film: TMDB.Film, _ seasons: ClosedRange<Int>?) async throws -> String? {
        if film.series, let seasons, seasons.count == 1, let text = try? await season(film, seasons.lowerBound) { return text }
        return try await overview(film)
    }
}

extension TileLookup {
    init(_ model: AppModel, showsTMDBText: Bool) {
        self.init(usesTMDB: model.hasTMDBKey, showsTMDBText: showsTMDBText,
                  details: { await model.awaitDetails($0) },
                  film: { try await Services.tmdb.film(imdbID: $0) },
                  season: { try await Services.tmdb.seasonOverview(of: $0, season: $1) },
                  overview: { try await model.filmOverview($0) },
                  trailer: { await model.filmTrailer($0) })
    }
}

struct TileInfoView: View {
    @Environment(\.rowScale) private var scale
    let info: TileInfo
    let retry: () -> Void
    @State private var showsAll = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if info.loading {
                ProgressView().controlSize(.small)
            } else if let d = info.description {
                // Az nCore leírása hosszú is lehet, de a kiadásoknak a közelben kell maradniuk.
                let long = d.text.count > 700 || d.text.filter(\.isNewline).count > 8
                VStack(alignment: .leading, spacing: 4) {
                    Text(d.text).lineLimit(long && !showsAll ? 8 : nil).textSelection(.enabled)
                    if long { Button(showsAll ? "Kevesebb" : "Teljes leírás") { showsAll.toggle() }.buttonStyle(.link) }
                    Text(d.isTMDB ? "Leírás: TMDB" : "Leírás: nCore").font(.system(size: 10 * scale)).foregroundStyle(.secondary)
                }
            } else if info.failed {
                HStack { Text("A leírás most nem tölthető be.").foregroundStyle(.secondary); Button("Újra", action: retry) }
            }
            if let url = info.trailer { TrailerButton(url: url) }
        }
        .font(.system(size: 13 * scale)).frame(maxWidth: .infinity, alignment: .leading)
    }

    static func isEmpty(_ i: TileInfo) -> Bool { !i.loading && i.description == nil && !i.failed && i.trailer == nil }
}
