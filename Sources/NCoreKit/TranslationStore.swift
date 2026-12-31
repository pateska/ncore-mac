import Foundation

/// Egy elindított, de még el nem mentett fordítás.
public struct PendingTranslation: Codable, Equatable, Identifiable, Sendable {
    /// A SubDL kérésazonosítója.
    public var id: String
    /// Melyik felirathoz tartozik.
    public var subtitle: String
    /// Az elkészült fájl neve kiterjesztés nélkül.
    public var name: String
    public var started: Date

    public init(id: String, subtitle: Subtitle, started: Date) {
        self.id = id
        self.subtitle = subtitle.id
        self.started = started
        let source = subtitle.fileName ?? subtitle.name
        let known = SubtitleArchive.extensions.contains((source as NSString).pathExtension.lowercased())
        var stem = known ? (source as NSString).deletingPathExtension : source
        // A forrás nyelvjelölése nem maradhat a magyar felirat nevében.
        stem = stem.replacingOccurrences(of: "(?i)[._ -](?:en|eng|english)$", with: "", options: .regularExpression)
        name = stem + ".hu"
    }
}

/// A függő fordítások a lemezen, hogy az app újraindítása után se kelljen újat indítani.
public struct TranslationStore: Sendable {
    /// Ennél régebbi feladatot már nem érdemes keresni.
    static let lifetime: TimeInterval = 14 * 86400
    let file: URL
    public private(set) var jobs: [PendingTranslation]

    public init(directory: URL, now: Date = Date()) {
        file = directory.appendingPathComponent("forditasok.json")
        let all = (try? JSONDecoder().decode([PendingTranslation].self, from: Data(contentsOf: file))) ?? []
        jobs = all.filter { now.timeIntervalSince($0.started) < Self.lifetime }
    }

    public mutating func add(_ job: PendingTranslation) throws {
        jobs.removeAll { $0.id == job.id }
        jobs.append(job)
        try save()
    }

    public mutating func remove(_ id: String) {
        jobs.removeAll { $0.id == id }
        try? save()
    }

    private func save() throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(jobs).write(to: file, options: .atomic)
    }
}

/// Mikor nézze meg újra a fordítást: egyre ritkábban, és nem a végtelenségig.
public enum TranslationPolling {
    public static let limit: TimeInterval = 30 * 60
    public static func delay(_ attempt: Int) -> TimeInterval { [3, 5, 8, 12, 20][safe: attempt] ?? 30 }
}

private extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
