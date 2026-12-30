import CryptoKit
import Foundation
import ImageIO

public enum ImageError: Error, Equatable { case missing, failed }

/// Képek letöltése újrapróbálással, memória- és méretkorlátos lemezgyorsítótárral.
public actor ImageLoader {
    public typealias Transport = @Sendable (URL) async throws -> (Data, Int)

    /// Egy kép a memóriában; `full`, ha a forrás teljes felbontásában van meg.
    struct Decoded { let image: CGImage; let full: Bool }

    /// Azonnal, várakozás nélkül elérhető, hogy görgetéskor ne villogjanak a képek.
    public final class Memory: @unchecked Sendable {
        private final class Entry { let value: Decoded; init(_ v: Decoded) { value = v } }
        private let cache = NSCache<NSURL, Entry>()
        init(limit: Int) { cache.totalCostLimit = limit }

        /// A megjelenítéshez elég nagy, de annál legfeljebb kétszer nagyobb kép.
        public func image(_ url: URL, pixels: Int) -> CGImage? {
            guard let hit = cache.object(forKey: url as NSURL)?.value else { return nil }
            let edge = max(hit.image.width, hit.image.height)
            return edge <= pixels * 2 && (hit.full || edge >= pixels) ? hit.image : nil
        }

        /// Bármekkora meglévő kép, amíg a megfelelő méretű elkészül.
        public func any(_ url: URL) -> CGImage? { cache.object(forKey: url as NSURL)?.value.image }

        func store(_ d: Decoded, _ url: URL) {
            cache.setObject(Entry(d), forKey: url as NSURL, cost: d.image.bytesPerRow * d.image.height)
        }
    }

    /// A dekódolási méretek; a köztes nagyítások a következő nagyobbat kapják.
    public static func bucket(_ pixels: Double) -> Int {
        [256, 384, 512, 768, 1024, 1536].first { Double($0) >= pixels } ?? 2048
    }

    public nonisolated let memory: Memory
    private let directory: URL
    private let limit: Int
    private let delays: [Double]
    private let transport: Transport
    private var running: [URL: Task<Data, Error>] = [:]
    /// A sikertelen címeket egy ideig nem kérjük újra minden görgetésnél; a kattintás ezt törli.
    private var failures: [URL: (error: ImageError, until: Date)] = [:]
    private var writes = 0

    public init(directory: URL, limit: Int = 300 << 20, memoryLimit: Int = 150 << 20, delays: [Double] = [0.5, 1.5], transport: @escaping Transport) {
        self.directory = directory
        self.limit = limit
        memory = Memory(limit: memoryLimit)
        self.delays = delays
        self.transport = transport
    }

    /// A képet a megadott képpontméretre kicsinyítve adja; más méret kérése a letöltött fájlból készül el.
    public func image(_ url: URL, pixels: Int = 512, retryFailed: Bool = false) async throws -> CGImage {
        if let hit = memory.image(url, pixels: pixels) { return hit }
        if retryFailed { failures[url] = nil }
        if let f = failures[url], f.until > Date() { throw f.error }
        do {
            let data = try await data(url)
            // Amíg a fájlra vártunk, egy másik nézet már elkészíthette.
            if let hit = memory.image(url, pixels: pixels) { return hit }
            guard let decoded = Self.decode(data, pixels: pixels) else {
                try? FileManager.default.removeItem(at: file(url))
                throw ImageError.failed
            }
            memory.store(decoded, url)
            failures[url] = nil
            return decoded.image
        } catch {
            let e = error as? ImageError ?? .failed
            failures[url] = (e, Date().addingTimeInterval(e == .missing ? 3600 : 60))
            throw e
        }
    }

    /// Egy címet egyszerre csak egyszer tölt le, akkor is, ha több méretben kell.
    private func data(_ url: URL) async throws -> Data {
        if let task = running[url] { return try await task.value }
        // Saját feladatban fut, így a nézet eltűnése nem szakítja meg a letöltést.
        let task = Task { try await load(url) }
        running[url] = task
        defer { running[url] = nil }
        return try await task.value
    }

    private func file(_ url: URL) -> URL {
        directory.appendingPathComponent(SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined())
    }

    private func load(_ url: URL) async throws -> Data {
        let file = file(url)
        if let data = try? Data(contentsOf: file) {
            if Self.edge(data) != nil {
                try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
                return data
            }
            try? FileManager.default.removeItem(at: file)
        }
        for delay in [0] + delays {
            if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
            var missing = true
            for candidate in Self.candidates(url) {
                guard let (data, status) = try? await transport(candidate) else { missing = false; continue }
                // Ami nem kép (például hibaoldal), az is sikertelen letöltés.
                if status == 200, Self.edge(data) != nil {
                    store(data, file)
                    return data
                }
                if ![404, 410].contains(status) { missing = false }
            }
            if missing { throw ImageError.missing }
        }
        throw ImageError.failed
    }

    /// A http címet előbb https-en próbálja; az nCore-t titkosítatlanul sosem éri el.
    static func candidates(_ url: URL) -> [URL] {
        guard url.scheme?.lowercased() == "http", var c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return [url] }
        c.scheme = "https"
        if c.port == 80 { c.port = nil }
        guard let secure = c.url else { return [url] }
        let host = url.host?.lowercased() ?? ""
        return host == "ncore.pro" || host.hasSuffix(".ncore.pro") ? [secure] : [secure, url]
    }

    /// A kép hosszabbik oldala képpontban, dekódolás nélkül.
    static func edge(_ data: Data) -> Int? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return max(w, h)
    }

    static func decode(_ data: Data, pixels: Int) -> Decoded? {
        guard let edge = edge(data), let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: min(pixels, edge),
              ] as CFDictionary) else { return nil }
        return Decoded(image: image, full: edge <= pixels)
    }

    private func store(_ data: Data, _ file: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
        if writes % 50 == 0 { trim() }
        writes += 1
    }

    /// A legrégebben használt képeket törli, amíg a mappa a korlát 80%-a alá nem kerül.
    func trim() {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        let files = ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))) ?? [])
            .compactMap { f in (try? f.resourceValues(forKeys: keys)).map { (f, $0.fileSize ?? 0, $0.contentModificationDate ?? .distantPast) } }
            .sorted { $0.2 < $1.2 }
        var total = files.reduce(0) { $0 + $1.1 }
        guard total > limit else { return }
        for f in files where total > limit * 4 / 5 {
            try? FileManager.default.removeItem(at: f.0)
            total -= f.1
        }
    }
}
