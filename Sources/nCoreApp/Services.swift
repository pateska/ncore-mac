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

    static let subdl = SubDLClient { request in
        let (bytes, response) = try await anonymous.bytes(for: request, delegate: SubDLRedirects())
        // Hibásan nagy válasz ne töltse meg a memóriát.
        var data = Data()
        for try await b in bytes {
            data.append(b)
            if data.count > SubtitleArchive.downloadLimit { throw SubtitleFileError.tooLarge }
        }
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    /// Átirányítást nem követ, hogy a belépési kulcs csak a megadott szerverhez mehessen.
    static let jellyfin: JellyfinClient.Transport = { request in
        let (data, response) = try await anonymous.data(for: request, delegate: NoRedirects())
        let http = response as? HTTPURLResponse
        return (data, http?.statusCode ?? 0, http?.value(forHTTPHeaderField: "Location"))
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

/// A kulcsok a macOS kulcskarikájában.
enum Keychain: String {
    case tmdb = "TMDB", subdl = "SubDL", jellyfin = "Jellyfin"

    private var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "local.ncore.mac.\(rawValue.lowercased())", kSecAttrAccount: "api-key"]
    }

    static func read(_ item: Keychain) -> String? {
        var out: CFTypeRef?
        guard SecItemCopyMatching(item.query.merging([kSecReturnData: true]) { $1 } as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ value: String?, to item: Keychain) -> Bool {
        let removed = SecItemDelete(item.query as CFDictionary)
        guard let value else { return removed == errSecSuccess || removed == errSecItemNotFound }
        let new = item.query.merging([kSecValueData: Data(value.utf8), kSecAttrLabel: "nCore – \(item.rawValue)-kulcs"]) { $1 }
        return SecItemAdd(new as CFDictionary, nil) == errSecSuccess
    }
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? { nil }
}

/// A kulcs fejlécben megy, ezért idegen címre átirányításkor le kell venni.
private final class SubDLRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? {
        SubDL.redirected(request)
    }
}
