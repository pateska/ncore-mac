import Foundation

public final class NCoreClient: Sendable {
    public static let shared = NCoreClient()
    private let session: URLSession

    public init() {
        let c = URLSessionConfiguration.default
        c.httpCookieStorage = .shared
        c.timeoutIntervalForRequest = 20
        session = URLSession(configuration: c)
    }

    private func get(_ url: URL) async throws -> Data {
        let (data, response) = try await session.data(from: url)
        if response.url?.path.hasSuffix("/login.php") == true { throw NCoreError.notLoggedIn }
        guard response.url?.scheme == "https" else { throw NCoreError.unexpectedPage }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw NCoreError.badStatus(code) }
        return data
    }

    public func search(_ query: Query, page: Int) async throws -> SearchPage {
        try Parser.search(String(decoding: try await get(query.url(page: page)), as: UTF8.self))
    }

    public func details(id: String) async throws -> TorrentDetails {
        let url = URL(string: "https://ncore.pro/torrents.php?action=details&id=\(id)")!
        do { return try Parser.details(String(decoding: try await get(url), as: UTF8.self)) } catch NCoreError.badStatus(404) {
            throw NCoreError.torrentMissing
        }
    }

    /// Ugyanaz a kérés, amit az oldal „NFO: Mutat” gombja küld.
    public func nfo(id: String) async throws -> String {
        try Parser.nfo(try await get(URL(string: "https://ncore.pro/ajax.php?action=nfo&id=\(id)&details=1")!))
    }

    public func torrentFile(id: String, key: String?) async throws -> Data {
        let url: URL
        if let key, let u = URL(string: "https://ncore.pro/torrents.php?action=download&id=\(id)&key=\(key)") {
            url = u
        } else if let u = try await details(id: id).downloadURL {
            url = u
        } else {
            throw NCoreError.unexpectedPage
        }
        let data = try await get(url)
        // A torrent fájl bencode szótár, tehát "d" betűvel kezdődik.
        guard data.first == UInt8(ascii: "d") else { throw NCoreError.notATorrent }
        return data
    }
}
