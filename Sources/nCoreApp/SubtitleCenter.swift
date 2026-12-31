import AppKit
import NCoreKit
import SwiftUI

/// A feliratok keresése, letöltése és fordítása. Az appéhoz tartozik, ezért a lap elhagyásakor semmi sem szakad meg.
@MainActor
final class SubtitleCenter: ObservableObject {
    struct Found {
        var items: [Subtitle] = []
        var loading = false
        var error: SubDLError?
        /// Csak az számít hiányzó magyarnak, amit keresett is.
        var languages = Subtitle.Language.standard
        var hasHungarian: Bool { items.contains { $0.language == .hungarian } }
    }

    enum FileState: Equatable { case working, saved([URL]), failed(String) }

    enum JobState: Equatable {
        /// Az indító kérés válaszára vár; ilyenkor nem indulhat másik.
        case starting
        case running(Int?)
        /// Már fut vagy kész a SubDL-en, csak az elhozása állt meg. Folytatásakor nem indul új fordítás.
        case paused(String)
        case saved([URL])
        /// Nem jött létre vagy nem sikerült; új indítható.
        case failed(String)

        var allowsStart: Bool { if case .failed = self { true } else { false } }
    }

    @Published private(set) var hasKey = false
    @Published private(set) var found: [Torrent.ID: Found] = [:]
    @Published private(set) var files: [Subtitle.ID: FileState] = [:]
    @Published private(set) var jobs: [Subtitle.ID: JobState] = [:]
    @Published private(set) var quota = TranslationQuota()
    /// A SubDL szerint a csomagban nincs fordítás.
    @Published private(set) var notEntitled = false
    var notify: (String) -> Void = { _ in }

    private let client: SubDLClient
    private var store: TranslationStore
    private let folder: () -> URL
    private let wait: @Sendable (TimeInterval) async throws -> Void
    private var searches: [Torrent.ID: Task<Void, Never>] = [:]
    private var polls: [String: Task<Void, Never>] = [:]
    private var quotaTask: Task<Void, Never>?

    init(client: SubDLClient = Services.subdl, directory: URL = Services.support, folder: @escaping () -> URL = { SubtitleFolder.current },
         wait: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) {
        self.client = client
        self.folder = folder
        self.wait = wait
        store = TranslationStore(directory: directory)
        for job in store.jobs { jobs[job.subtitle] = .paused("Folytatásra vár.") }
    }

    /// Kulcscsere után a korábbi eredmény és jogosultság nem érvényes, a függő fordítások viszont megmaradnak.
    func useKey(_ key: String?) async {
        await client.setKey(key)
        hasKey = key != nil
        searches.values.forEach { $0.cancel() }
        polls.values.forEach { $0.cancel() }
        quotaTask?.cancel()
        searches = [:]
        polls = [:]
        found = [:]
        quota = .init()
        notEntitled = false
        for job in store.jobs {
            if hasKey { poll(job) } else { jobs[job.subtitle] = .paused(SubDLError.noKey.localizedDescription) }
        }
    }

    // MARK: Keresés és letöltés

    func search(_ q: SubtitleQuery, for id: Torrent.ID) {
        guard found[id]?.loading != true else { return }
        guard hasKey else { found[id] = Found(error: .noKey); return }
        found[id] = Found(loading: true, languages: q.languages)
        searches[id] = Task {
            var state = Found(languages: q.languages)
            do { state.items = try await client.search(q) } catch { state.error = error as? SubDLError ?? .failed }
            guard !Task.isCancelled else { return }
            found[id] = state
            if !state.hasHungarian, q.languages.contains(.hungarian), state.items.contains(where: \.isTranslatable) { refreshQuota() }
        }
    }

    /// Új kereséshez: a régi, esetleg még futó keresés eredménye már nem kell.
    func forget(_ id: Torrent.ID) {
        searches[id]?.cancel()
        searches[id] = nil
        found[id] = nil
    }

    func download(_ s: Subtitle) {
        guard files[s.id] != .working else { return }
        files[s.id] = .working
        Task {
            do {
                let data = try await client.download(s)
                files[s.id] = .saved(try await save(data, name: s.fileName ?? s.name) { $0 })
            } catch { files[s.id] = .failed(error.localizedDescription) }
        }
    }

    /// A kibontás nem a fő szálon fut.
    private func save(_ data: Data, name: String, rename: @escaping @Sendable ([SubtitleArchive.Item]) -> [SubtitleArchive.Item]) async throws -> [URL] {
        let folder = folder()
        return try await Task.detached { try SubtitleArchive.save(rename(try SubtitleArchive.items(data, name: name)), to: folder) }.value
    }

    // MARK: Fordítás

    /// Csak akkor jelenik meg a gomb, ha nincs magyar felirat, és nem biztos, hogy a csomagban nincs fordítás.
    func offersTranslation(_ id: Torrent.ID) -> Bool {
        found[id]?.hasHungarian == false && found[id]?.languages.contains(.hungarian) == true && !notEntitled && quota.eligible != false
    }

    /// Egyszerre egy fordítás fut; a megállt nem számít annak.
    var isTranslating: Bool {
        jobs.values.contains { if case .starting = $0 { true } else if case .running = $0 { true } else { false } }
    }

    func translate(_ s: Subtitle) {
        guard s.isTranslatable, !isTranslating, jobs[s.id]?.allowsStart ?? true else { return }
        // Még a kérés előtt, így a dupla kattintás sem indíthat kettőt.
        jobs[s.id] = .starting
        Task {
            do {
                let job = try await client.startTranslation(of: s)
                let pending = PendingTranslation(id: job.id, subtitle: s, started: Date())
                do { try store.add(pending) } catch { notify("A fordítás fut, de az app bezárása után nem folytatható: a feladatot nem sikerült menteni.") }
                refreshQuota()
                poll(pending, first: job)
            } catch {
                switch error as? SubDLError ?? .failed {
                case .notEntitled:
                    notEntitled = true
                    jobs[s.id] = nil
                case .translationQuota:
                    quota.remaining = 0
                    jobs[s.id] = .failed(SubDLError.translationQuota.localizedDescription)
                case .failed, .offline:
                    // A kérés célba is érhetett, csak a válasz veszett el.
                    jobs[s.id] = .failed("Nem jött érvényes válasz, ezért nem biztos, hogy a fordítás elindult. Újraindítás előtt nézd meg a SubDL oldalán, mert egy új fordítás a keretedből megy.")
                case let e: jobs[s.id] = .failed(e.localizedDescription)
                }
            }
        }
    }

    /// A már elindított fordítás elhozása; új fordítást nem indít.
    func resume(_ s: Subtitle) {
        if hasKey, let job = store.jobs.first(where: { $0.subtitle == s.id }) { poll(job) }
    }

    private func poll(_ pending: PendingTranslation, first: TranslationJob? = nil) {
        polls[pending.id]?.cancel()
        jobs[pending.subtitle] = .running(first?.progress)
        polls[pending.id] = Task {
            let start = Date()
            var job = first, attempt = 0
            while !Task.isCancelled {
                do {
                    // Folytatáskor az első kérdés azonnal mehet.
                    if job == nil { job = try await client.translation(pending.id) }
                    guard !Task.isCancelled, let now = job else { return }
                    switch now.phase {
                    case .ready:
                        let urls = try await fetch(pending)
                        store.remove(pending.id)
                        jobs[pending.subtitle] = .saved(urls)
                        refreshQuota()
                        notify("Elkészült a magyar felirat: \(urls.first?.lastPathComponent ?? pending.name)")
                        return
                    case .failed:
                        store.remove(pending.id)
                        jobs[pending.subtitle] = .failed("A SubDL-nek nem sikerült a fordítás. A leírása szerint ez nem fogyaszt a keretből, ezért újra elindíthatod.")
                        refreshQuota()
                        return
                    case .running: jobs[pending.subtitle] = .running(now.progress)
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    switch error as? SubDLError {
                    case .missing:
                        store.remove(pending.id)
                        jobs[pending.subtitle] = .failed("A SubDL már nem találja ezt a fordítást.")
                        return
                    // Átmeneti hiba, vagy a fájl még nincs kész: később újra megnézi.
                    case .failed, .offline, .quota, .needsEpisode: break
                    default:
                        jobs[pending.subtitle] = .paused(error.localizedDescription)
                        return
                    }
                }
                job = nil
                guard Date().timeIntervalSince(start) < TranslationPolling.limit else {
                    jobs[pending.subtitle] = .paused("A fordítás a szokásosnál tovább tart. Később folytathatod, új fordítás nem indul.")
                    return
                }
                do { try await wait(TranslationPolling.delay(attempt)) } catch { return }
                attempt += 1
            }
        }
    }

    private func fetch(_ p: PendingTranslation) async throws -> [URL] {
        let name = p.name
        return try await save(try await client.translatedFile(p.id), name: name) { items in
            items.map { i in
                let file = i.name as NSString
                let stem = items.count == 1 ? name : file.deletingPathExtension + ".hu"
                return .init(name: "\(stem).\(file.pathExtension)", data: i.data)
            }
        }
    }

    /// Ha nem sikerül, a szám egyszerűen nem jelenik meg.
    private func refreshQuota() {
        quotaTask?.cancel()
        quotaTask = Task {
            guard let q = try? await client.quota(), !Task.isCancelled else { return }
            quota = q
        }
    }
}

/// A feliratok mappája; alapból a Letöltések.
enum SubtitleFolder {
    static var standard: URL { FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0] }
    static var current: URL {
        UserDefaults.standard.string(forKey: SettingsKey.subtitleFolder).map { URL(fileURLWithPath: $0, isDirectory: true) } ?? standard
    }
}
