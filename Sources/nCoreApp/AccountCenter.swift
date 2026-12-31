import NCoreKit
import SwiftUI

/// A bejelentkezett fiók és a hit'n'run oldal. Csak induláskor, belépés után és kézi frissítéskor kérdez.
@MainActor
final class AccountCenter: ObservableObject {
    enum State { case unknown, signedOut, signedIn }
    @Published private(set) var state = State.unknown
    @Published private(set) var account = Account()
    @Published private(set) var hitRuns: HitRunPage?
    @Published private(set) var error: String?
    @Published private(set) var loading = false
    private let profile: () async throws -> Account
    private let page: () async throws -> HitRunPage
    private var task: Task<Void, Never>?

    init(profile: @escaping () async throws -> Account = { try await NCoreClient.shared.profile() },
         page: @escaping () async throws -> HitRunPage = { try await NCoreClient.shared.hitRuns() }) {
        self.profile = profile
        self.page = page
    }

    /// Hány torrent vár még seedelésre; nil, ha nem tudni.
    var owing: Int? { hitRuns?.owing.count }

    /// Egy betöltött keresőoldal fejléce. Frissebb az értéke, ezért felülírja a régit.
    func update(_ header: Account) {
        state = .signedIn
        if let name = header.name, let old = account.name, name != old { clear(); state = .signedIn }
        let new = header.filled(from: account)
        if new != account { account = new }
    }

    func signedOut() {
        clear()
        state = .signedOut
    }

    private func clear() {
        task?.cancel()
        account = Account()
        hitRuns = nil
        error = nil
        loading = false
    }

    /// `hitRuns` nélkül a hit'n'run oldalt nem kéri le, ha a kártyán ki van kapcsolva.
    func load(hitRuns wanted: Bool) {
        task?.cancel()
        loading = true
        task = Task {
            var expired = false
            do {
                let own = try await profile()
                guard !Task.isCancelled else { return }
                account = own.filled(from: account)
                state = .signedIn
            } catch NCoreError.notLoggedIn { expired = true } catch {}
            guard !Task.isCancelled else { return }
            if wanted, !expired {
                do {
                    let new = try await page()
                    guard !Task.isCancelled else { return }
                    (hitRuns, error, state) = (new, nil, .signedIn)
                } catch NCoreError.notLoggedIn { expired = true } catch {
                    guard !Task.isCancelled else { return }
                    // A régi szám már félrevezető lehet.
                    hitRuns = nil
                    self.error = error.localizedDescription
                }
            }
            guard !Task.isCancelled else { return }
            if expired { signedOut() }
            loading = false
        }
    }
}

/// A profilkép; amíg nincs vagy nem jön meg, a név kezdőbetűje látszik.
struct AccountPicture: View {
    @Environment(\.displayScale) private var displayScale
    let account: Account
    let size: CGFloat
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            Circle().fill(Color.accentColor.gradient)
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFill().frame(width: size, height: size)
            } else if let c = account.name?.first {
                Text(String(c).uppercased()).font(.system(size: size * 0.45, weight: .semibold)).foregroundStyle(.white)
            } else {
                Image(systemName: "person.fill").font(.system(size: size * 0.45)).foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size).clipShape(Circle()).accessibilityHidden(true)
        .task(id: account.picture) {
            image = nil
            guard let url = account.picture else { return }
            let new = try? await Services.images.image(url, pixels: ImageLoader.bucket(size * displayScale), retryFailed: true)
            if !Task.isCancelled { image = new }
        }
    }
}

/// Az oldalsáv tetején, a macOS Beállításainak fióksorához hasonlóan.
struct AccountCard: View {
    @ObservedObject var center: AccountCenter
    @AppStorage(SettingsKey.showRatio) private var showRatio = true
    @AppStorage(SettingsKey.showHitRun) private var showHitRun = true

    var body: some View {
        HStack(spacing: 9) {
            AccountPicture(account: center.account, size: 38)
            VStack(alignment: .leading, spacing: 2) {
                Text(center.state == .signedOut ? "Bejelentkezés" : center.account.name ?? "nCore-fiók")
                    .font(.system(size: 13, weight: .bold)).lineLimit(1).truncationMode(.tail)
                if let note { Text(note).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8) }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 5).contentShape(Rectangle())
        .help(center.state == .signedOut ? "Belépés az nCore oldalán" : center.account.name.map { "\($0) – hit'n'run lista" } ?? "Hit'n'run lista")
        .accessibilityElement(children: .combine)
    }

    private var note: String? {
        if center.state == .signedOut { return "Nem vagy belépve" }
        let parts = [showRatio ? center.account.ratio.map { "Arány: \($0)" } : nil, showHitRun ? center.owing.map { "H&R: \($0)" } : nil].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// A még seedelésre váró torrentek.
struct HitRunView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var center: AccountCenter
    @Environment(\.rowScale) private var scale
    let filter: String
    @State private var open: Set<HitRun.ID> = []

    var body: some View {
        if center.state == .signedOut {
            ContentUnavailableView {
                Label("Nem vagy bejelentkezve", systemImage: "person.crop.circle")
            } description: { Text("A fiókod adataihoz lépj be az nCore oldalán.") } actions: { Button("Bejelentkezés") { model.login() } }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    if let page = center.hitRuns { list(page) } else if center.loading { ProgressView().frame(maxWidth: .infinity).padding() } else {
                        FlowLayout(spacing: 8) {
                            Text(center.error ?? "A hit'n'run lista még nincs betöltve.").foregroundStyle(.secondary)
                            Button("Betöltés") { center.load(hitRuns: true) }
                        }
                    }
                }
                .font(.system(size: 13 * scale)).frame(maxWidth: .infinity, alignment: .leading).padding(20)
            }
            .onAppear { if center.hitRuns == nil, !center.loading { center.load(hitRuns: true) } }
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            AccountPicture(account: center.account, size: 56 * min(scale, 1.4))
            VStack(alignment: .leading, spacing: 3) {
                Text(center.account.name ?? "nCore-fiók").font(.system(size: 17 * scale, weight: .bold)).lineLimit(1)
                if let r = center.account.ratio { Text("Arány: \(r)").foregroundStyle(.secondary) }
            }
        }
    }

    @ViewBuilder private func list(_ page: HitRunPage) -> some View {
        if !page.summary.isEmpty {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 3) {
                ForEach(page.summary, id: \.self) { r in GridRow { Text(r.label).foregroundStyle(.secondary); Text(r.value).monospacedDigit() } }
            }
        }
        let all = page.owing, rows = all.filter { t in filter.split(separator: " ").allSatisfy { t.title.localizedStandardContains($0) } }
        VStack(alignment: .leading, spacing: 4) {
            Text(all.isEmpty ? "Seedelésre vár" : "Seedelésre vár (\(all.count))").font(.system(size: 15 * scale, weight: .bold)).accessibilityAddTraits(.isHeader)
            Text("Amíg le nem telik a hátralévő idő, vagy az arány el nem éri az 1,0-t.").font(.system(size: 11 * scale)).foregroundStyle(.secondary)
        }
        if all.isEmpty {
            Label("Nincs seedelésre váró torrented.", systemImage: "checkmark.circle.fill").foregroundStyle(.green).padding(.vertical, 6)
        } else if rows.isEmpty {
            Text("Nincs találat.").foregroundStyle(.secondary)
        }
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { t in
                Divider()
                Button { if open.remove(t.id) == nil { open.insert(t.id) } } label: { HitRunRow(torrent: t, isOpen: open.contains(t.id)) }
                    .buttonStyle(.plain).accessibilityValue(open.contains(t.id) ? "Lenyitva" : "Összecsukva")
                if open.contains(t.id) {
                    DetailBody(torrent: t.torrent(type: model.details[t.id]?.type), inline: true).padding(.leading, 22).padding(.bottom, 14)
                }
            }
        }
    }
}

private struct HitRunRow: View {
    @Environment(\.rowScale) private var scale
    let torrent: HitRun
    let isOpen: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary).rotationEffect(.degrees(isOpen ? 90 : 0))
            VStack(alignment: .leading, spacing: 4 * scale) {
                Text(torrent.title).font(.system(size: 12 * scale, weight: .medium)).multilineTextAlignment(.leading)
                FlowLayout(spacing: 12 * scale, lineSpacing: 3) {
                    if !torrent.remaining.isEmpty { Label("Még \(torrent.remaining)", systemImage: "clock").foregroundStyle(.orange) }
                    if !torrent.status.isEmpty { Text(torrent.status) }
                    if !torrent.ratio.isEmpty { Text("Arány: \(torrent.ratio)") }
                    if !torrent.uploaded.isEmpty { Label(torrent.uploaded, systemImage: "arrow.up").foregroundStyle(.green).help("Feltöltve") }
                    if !torrent.downloaded.isEmpty { Label(torrent.downloaded, systemImage: "arrow.down").foregroundStyle(.red).help("Letöltve") }
                }
                .font(.system(size: 11 * scale)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 8).contentShape(Rectangle())
    }
}
