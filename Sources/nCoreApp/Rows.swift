import NCoreKit
import SwiftUI

/// Letöltés és kedvenc gomb egy torrenthez.
struct TorrentButtons: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.rowScale) private var scale
    let torrent: Torrent

    var body: some View {
        VStack(spacing: 8 * scale) {
            Button { model.download(torrent) } label: { Image(systemName: "arrow.down.circle") }
                .help("Megnyitás a qBittorrentben").accessibilityLabel("Megnyitás a qBittorrentben")
            FavouriteButton(torrent: torrent)
        }
        .font(.system(size: 17 * min(scale, 1.5))).buttonStyle(.borderless)
    }
}

struct FavouriteButton: View {
    @EnvironmentObject private var model: AppModel
    let torrent: Torrent
    var titled = false

    var body: some View {
        let on = model.favourites.contains(torrent.id)
        let text = on ? "Eltávolítás a kedvencekből" : "Hozzáadás a kedvencekhez"
        Button { model.toggleFavourite(torrent) } label: {
            if titled {
                Label(on ? "Kedvenc" : "Kedvencekhez", systemImage: on ? "star.fill" : "star")
            } else {
                Image(systemName: on ? "star.fill" : "star").foregroundStyle(on ? AnyShapeStyle(.yellow) : AnyShapeStyle(.secondary))
            }
        }
        .help(text).accessibilityLabel(text)
    }
}

struct TorrentMenu: View {
    @EnvironmentObject private var model: AppModel
    let torrent: Torrent

    var body: some View {
        Button("Megnyitás a qBittorrentben") { model.download(torrent) }
        Button(model.favourites.contains(torrent.id) ? "Eltávolítás a kedvencekből" : "Hozzáadás a kedvencekhez") {
            model.toggleFavourite(torrent)
        }
    }
}

struct ScoreView: View {
    let score: Double
    var source = "IMDb"

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "star.fill").foregroundStyle(.yellow)
            Text(score.formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "hu")))).fontWeight(.semibold)
        }
        .help("\(source)-pontszám").accessibilityElement(children: .ignore)
        .accessibilityLabel("\(source)-pontszám: \(score.formatted(.number.precision(.fractionLength(1))))")
    }
}

/// Méret, seederek, dátum egy sorban, keskeny helyen több sorba törve.
struct TorrentMeta: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.rowScale) private var scale
    let torrent: Torrent
    var showScore = true

    var body: some View {
        FlowLayout(spacing: 10 * scale, lineSpacing: 3 * scale) {
            if showScore, let score = model.score(torrent) { ScoreView(score: score) }
            Text(Category.label(forType: torrent.type))
            Text(torrent.size)
            count(torrent.seeders, "arrow.up", .green, "Seederek")
            count(torrent.leechers, "arrow.down", .red, "Leecherek")
            if !torrent.uploaded.isEmpty { Text(torrent.uploaded).help("Feltöltve") }
        }
        .font(.system(size: 10 * scale)).lineLimit(1)
    }

    private func count(_ n: Int, _ icon: String, _ color: Color, _ name: String) -> some View {
        HStack(spacing: 3) { Image(systemName: icon); Text("\(n)") }.foregroundStyle(color)
            .help(name).accessibilityElement(children: .ignore).accessibilityLabel("\(name): \(n)")
    }
}

/// A cím és mellette az év; az év akkor is látszik, ha a cím nem fér ki.
struct Headline: View {
    let title: String
    let year: Int?
    var seen: SeenMark.Subject?

    init(title: String, year: Int?, seen: SeenMark.Subject? = nil) { (self.title, self.year, self.seen) = (title, year, seen) }
    init(torrent: Torrent) { self.init(title: torrent.readableTitle, year: torrent.releaseYear, seen: .torrents([torrent])) }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(title)
            if let year {
                Text(verbatim: "(\(year))").foregroundStyle(.secondary).fixedSize()
            }
            if let seen { SeenMark(subject: seen) }
        }
    }
}

/// A teljes release név csonkítás nélkül; a részletekben és a kiadások listájában is ez jelenik meg.
struct ReleaseName: View {
    @Environment(\.rowScale) private var scale
    let torrent: Torrent

    var body: some View {
        Text(torrent.title).font(.system(size: 12 * scale, weight: .medium)).foregroundStyle(.primary)
            .lineLimit(nil).fixedSize(horizontal: false, vertical: true).help(torrent.title)
    }
}

/// A sor borítója; kikapcsolt képnél nem foglal helyet, így a sor alacsonyabb.
struct RowCover: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.rowScale) private var scale
    let torrent: Torrent

    var body: some View {
        // A borító a szöveggel nő, de keskeny ablakban nem veheti el előle a helyet.
        let s = min(scale, 1.4)
        if model.applied.showsImage(torrent.type) {
            CoverView(torrent: torrent, height: 88 * s).frame(width: 60 * s, height: 88 * s).clipShape(RoundedRectangle(cornerRadius: 6))
        }
    }
}

struct TorrentText: View {
    @AppStorage(SettingsKey.hungarianTitles) private var hungarianTitles = true
    @Environment(\.rowScale) private var scale
    let torrent: Torrent

    var body: some View {
        let headline = Font.system(size: 13 * scale, weight: .semibold), lines = scale > 1.2 ? nil : 2 as Int?
        VStack(alignment: .leading, spacing: 4 * scale) {
            if hungarianTitles {
                Headline(torrent: torrent).font(headline).lineLimit(lines).help(torrent.title)
                if let other = torrent.otherTitle {
                    Text(other).font(.system(size: 11 * scale)).foregroundStyle(.secondary).lineLimit(1)
                }
                if !torrent.badges.isEmpty { BadgeRow(badges: torrent.badges) }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(torrent.title).lineLimit(lines)
                    SeenMark(subject: .torrents([torrent]))
                }
                .font(headline)
                if !torrent.altTitle.isEmpty {
                    Text(torrent.altTitle).font(.system(size: 13 * scale)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            TorrentMeta(torrent: torrent)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A sorra kattintva a részletek közvetlenül alatta nyílnak le, vagy felugró ablakban.
struct InlineTorrentRow: View {
    @EnvironmentObject private var model: AppModel
    let torrent: Torrent
    var popup = false

    var body: some View {
        let isOpen = !popup && model.expanded.contains(torrent.id)
        let open = { if popup { model.open(torrent) } else { model.toggle(torrent.id) } }
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                if !popup {
                    Button(action: open) {
                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(isOpen ? 90 : 0)).frame(maxHeight: .infinity).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityHidden(true)
                }
                // A borító külön elem, mert sikertelen betöltésnél a kattintás újratölti a képet.
                RowCover(torrent: torrent).onTapGesture(perform: open)
                Button(action: open) {
                    TorrentText(torrent: torrent).frame(maxHeight: .infinity).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(popup ? "" : isOpen ? "Lenyitva" : "Összecsukva")
                TorrentButtons(torrent: torrent)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .contextMenu { TorrentMenu(torrent: torrent) }
            if isOpen {
                DetailBody(torrent: torrent, inline: true)
                    .padding(.leading, 36).padding(.trailing, 20).padding(.top, 6).padding(.bottom, 18)
            }
            Divider()
        }
        .background(isOpen ? AnyShapeStyle(.quaternary.opacity(0.4)) : AnyShapeStyle(.clear))
    }
}
