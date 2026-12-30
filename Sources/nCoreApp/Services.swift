import Foundation
import NCoreKit
import Security

enum Services {
    static let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("nCore", isDirectory: true)
    private static let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("local.ncore.mac", isDirectory: true)

    /// Sütik nélküli kapcsolat minden külső kiszolgálóhoz.
    private static let anonymous: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.urlCache = nil
        c.timeoutIntervalForRequest = 20
        return URLSession(configuration: c)
    }()

    static let images = ImageLoader(directory: caches.appendingPathComponent("images", isDirectory: true)) { url in
        // Csak az nCore saját képeihez kell a bejelentkezés.
        let own = url.host.map(LoginSession.isNCore) == true
        let (data, response) = try await (own ? URLSession.shared : anonymous).data(from: url)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    static let tmdb = TMDBClient(file: caches.appendingPathComponent("tmdb.json")) { request in
        let (data, response) = try await anonymous.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    static let ratingsFile = support.appendingPathComponent("imdb-pontszamok.bin")

    /// Naponta legfeljebb egyszer tölti le az IMDb nyilvános pontszámait. Hiba esetén a régi fájl marad.
    static func updateRatings() async -> Ratings? {
        let modified = (try? FileManager.default.attributesOfItem(atPath: ratingsFile.path))?[.modificationDate] as? Date
        if let modified, Date().timeIntervalSince(modified) < 86400 { return nil }
        do {
            let (temp, response) = try await anonymous.download(from: URL(string: "https://datasets.imdbws.com/title.ratings.tsv.gz")!)
            defer { try? FileManager.default.removeItem(at: temp) }
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
            try Ratings.build(from: temp, to: ratingsFile)
            return Ratings(file: ratingsFile)
        } catch { return nil }
    }
}

/// A TMDB-kulcs a macOS kulcskarikájában.
enum Keychain {
    private static let query: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword, kSecAttrService: "local.ncore.mac.tmdb", kSecAttrAccount: "api-key",
    ]

    static func read() -> String? {
        var out: CFTypeRef?
        guard SecItemCopyMatching(query.merging([kSecReturnData: true]) { $1 } as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ value: String?) -> Bool {
        let removed = SecItemDelete(query as CFDictionary)
        guard let value else { return removed == errSecSuccess || removed == errSecItemNotFound }
        let item = query.merging([kSecValueData: Data(value.utf8), kSecAttrLabel: "nCore – TMDB-kulcs"]) { $1 }
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}
