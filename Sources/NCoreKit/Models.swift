import Foundation

public struct Torrent: Identifiable, Hashable, Sendable {
    public let id: String
    public var title = ""
    public var altTitle = ""
    public var type = ""
    public var coverURL: URL?
    public var size = ""
    public var uploaded = ""
    public var uploader = ""
    public var seeders = 0
    public var leechers = 0
    /// Release név helyett az olvasható cím, ha van; különben maga a cím.
    public var readableTitle = ""
    /// Megjelenési év, ha kiderül a névből, és a `readableTitle` nem tartalmazza.
    public var releaseYear: Int?
    public var badges: [Badge] = []
    public var seasons: ClosedRange<Int>?
    public var imdbID: String?
    /// Az nCore által kiírt IMDb-pontszám; elavult lehet.
    public var siteScore: Double?

    public var isSeries: Bool { Category.types(of: "Sorozat").contains(type) }
    /// Film vagy sorozat. Csak ezekhez jár pontszám, összevonás és TMDB-lekérés.
    public var isVideo: Bool { Category.videoTypes.contains(type) }
    /// A másik cím, ha eltér a kiírttól; ez lehet az eredeti cím.
    public var otherTitle: String? {
        let other = ReleaseInfo.headline(title: altTitle, altTitle: "").title
        return other.isEmpty || Grouping.titleKey(other) == Grouping.titleKey(readableTitle) ? nil : other
    }
    /// A név minden ismert címe összehasonlításhoz.
    var titleKeys: Set<String> {
        Set([ReleaseInfo.headline(title: title, altTitle: "").title, readableTitle, otherTitle ?? ""].map(Grouping.titleKey)).subtracting([""])
    }
    /// Az év akkor is, ha a kiírt cím már tartalmazza.
    var anyYear: Int? { releaseYear ?? ReleaseInfo.releaseYear(of: title) }

    /// A névből számolt mezők kitöltése.
    mutating func derive() {
        (readableTitle, releaseYear) = ReleaseInfo.headline(title: title, altTitle: altTitle)
        badges = ReleaseInfo.badges(name: title, type: type)
        seasons = ReleaseInfo.seasons(in: title)
    }
}

public struct SearchPage: Sendable {
    public var torrents: [Torrent]
    public var hasMore: Bool
    public var key: String?
    /// Ami az oldal fejlécéből a fiókról kiolvasható.
    public var account = Account()
}

public struct InfoRow: Hashable, Sendable {
    public let label: String
    public let value: String
    public let url: URL?
}

public struct TorrentDetails: Sendable {
    public var title = ""
    public var infoTitle = ""
    public var coverURL: URL?
    public var screenshots: [URL] = []
    /// Film/sorozat adatok (rendező, szereplők, IMDb...).
    public var info: [InfoRow] = []
    /// Torrent adatok (méret, seederek, feltöltve...).
    public var stats: [InfoRow] = []
    public var description = ""
    public var downloadURL: URL?
    public var imdbID: String?
    public var hasNFO = false
    /// Csak akkor kell, ha a torrent nem a listából nyílt meg.
    public var type: String?
}

public struct Category: Hashable, Identifiable, Sendable {
    public let name: String
    public let types: [String]
    public var children: [Category]?
    public var id: String { types.joined(separator: ",") }

    public static let all = Category(name: "Összes", types: ["all_own"], children: nil)

    private static func group(_ name: String, _ items: [(String, String)]) -> Category {
        Category(name: name, types: items.map(\.1),
                 children: items.map { Category(name: $0.0, types: [$0.1], children: nil) })
    }

    public static let groups: [Category] = [
        group("Film", [("HD magyar", "hd_hun"), ("HD angol", "hd"), ("SD magyar", "xvid_hun"), ("SD angol", "xvid"),
                       ("DVD magyar", "dvd_hun"), ("DVD angol", "dvd"), ("DVD9 magyar", "dvd9_hun"), ("DVD9 angol", "dvd9")]),
        group("Sorozat", [("HD magyar", "hdser_hun"), ("HD angol", "hdser"), ("SD magyar", "xvidser_hun"),
                          ("SD angol", "xvidser"), ("DVD magyar", "dvdser_hun"), ("DVD angol", "dvdser")]),
        group("Zene", [("MP3 magyar", "mp3_hun"), ("MP3 külföldi", "mp3"), ("Lossless magyar", "lossless_hun"),
                       ("Lossless külföldi", "lossless"), ("Klip", "clip")]),
        group("Játék", [("ISO", "game_iso"), ("RIP", "game_rip"), ("Konzol", "console")]),
        group("Könyv", [("Magyar", "ebook_hun"), ("Idegen nyelvű", "ebook")]),
        group("Program", [("ISO", "iso"), ("Egyéb", "misc"), ("Mobil", "mobil")]),
        group("XXX", [("SD", "xxx_xvid"), ("DVD", "xxx_dvd"), ("HD", "xxx_hd"), ("Képek", "xxx_imageset")]),
    ]

    private static let typeSets = Dictionary(uniqueKeysWithValues: groups.map { ($0.name, Set($0.types)) })
    static let videoTypes = types(of: "Film").union(types(of: "Sorozat"))
    static func types(of group: String) -> Set<String> { typeSets[group] ?? [] }

    public static func label(forType type: String) -> String {
        for g in groups {
            if let c = g.children?.first(where: { $0.types == [type] }) { return "\(g.name) · \(c.name)" }
        }
        return type
    }
}

public enum SearchField: String, CaseIterable, Sendable {
    case name, leiras, imdb, cimke
    public var label: String {
        switch self {
        case .name: "Cím"
        case .leiras: "Leírás"
        case .imdb: "IMDb"
        case .cimke: "Címke"
        }
    }
}

public enum SortField: String, CaseIterable, Sendable {
    case fid, name, size, seeders, leechers
    case completed = "times_completed"
    public var label: String {
        switch self {
        case .fid: "Feltöltés ideje"
        case .name: "Név"
        case .size: "Méret"
        case .seeders: "Seederek"
        case .leechers: "Leecherek"
        case .completed: "Letöltések"
        }
    }
}

public struct Query: Equatable, Sendable {
    public var text = ""
    public var field = SearchField.name
    public var types = ["all_own"]
    public var sort = SortField.fid
    public var descending = true
    public init() {}

    public func url(page: Int) -> URL {
        var q = [("oldal", String(page))]
        if types.count == 1 {
            q.append(("tipus", types[0]))
        } else {
            q += [("tipus", "kivalasztottak_kozott"), ("kivalasztott_tipus", types.joined(separator: ","))]
        }
        // Az oldal hibásan kezeli a leírásban keresést név szerinti rendezéssel.
        if !(field == .leiras && sort == .name) {
            q += [("miszerint", sort.rawValue), ("hogyan", descending ? "DESC" : "ASC")]
        }
        q += [("mire", text), ("miben", field.rawValue)]
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~,")
        let query = q.map { "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&")
        return URL(string: "https://ncore.pro/torrents.php?" + query)!
    }
}
