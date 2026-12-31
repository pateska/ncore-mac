import Foundation

/// Egy tulajdonság, ami a release névből (vagy a kategóriából) kiolvasható.
public struct Badge: Hashable, Sendable {
    public enum Kind: Sendable { case hungarian, foreign, episode, resolution, hdr, source, disc, audio, service }
    public let kind: Kind
    public let text: String
}

public enum ReleaseInfo {
    /// A megjelenítendő cím technikai jelölések nélkül. A mellette lévő cím nem mindig magyar: szóközökkel írt névnél
    /// többnyire a név a magyar cím ("Harcban élve BD25"), és mellette az eredeti áll ("Homefront").
    /// Az év külön jön, hogy hosszú, levágott cím mellett is látszódjon; nil, ha nincs, vagy a cím már tartalmazza.
    public static func headline(title: String, altTitle: String) -> (title: String, year: Int?) {
        let own = cleanTitle(title)
        let preferAlt = title.trimmingCharacters(in: .whitespaces).contains(where: \.isWhitespace)
            ? hasHungarianAccent(altTitle) && !hasHungarianAccent(own)
            : looksLikeRelease(title)
        let shown = !altTitle.isEmpty && preferAlt ? cleanTitle(altTitle) : own
        if let r = shown.range(of: "(?<=\\S)\\s*\\((?:19|20)[0-9]{2}\\)$", options: .regularExpression) {
            return (String(shown[..<r.lowerBound]), Int(shown.suffix(5).prefix(4)))
        }
        guard let y = releaseYear(of: title), find(String(y), in: shown) == nil else { return (shown, nil) }
        return (shown, y)
    }

    private static func hasHungarianAccent(_ s: String) -> Bool {
        s.precomposedStringWithCanonicalMapping.lowercased().contains { "áéíóöőúüű".contains($0) }
    }

    /// A névben szereplő megjelenési év. A név elején álló szám ("1917") és a jövőbeli év ("2049") a cím része.
    static func releaseYear(of name: String) -> Int? {
        guard looksLikeRelease(name) else { return nil }
        let name = normalize(name)
        let years = matches(year, in: name).filter {
            isPastYear(Int(name[$0])) && name[..<$0.lowerBound].contains { $0.isLetter || $0.isNumber }
        }
        let tag = tagStart(in: name)
        // Rendszerint a jelölések előtt áll, de lehet utánuk is ("Sorozat.S01E01.2020.1080p").
        return (years.last { tag == nil || $0.lowerBound < tag! } ?? years.first).flatMap { Int(name[$0]) }
    }

    private static func isPastYear(_ y: Int?) -> Bool {
        guard let y else { return false }
        return y <= Calendar.current.component(.year, from: Date()) + 1
    }

    static func looksLikeRelease(_ title: String) -> Bool {
        let name = normalize(title.trimmingCharacters(in: .whitespaces))
        if find(certainTag, in: name) != nil { return true }
        guard !title.contains(where: \.isWhitespace), title.contains(where: { "._-".contains($0) }) else { return false }
        return [year, episode, "WEB"].contains { find($0, in: name) != nil }
    }

    /// Levágja a cím végéről a technikai részt ("Cím 1080p remux" → "Cím"). Ha nincs ilyen, a cím változatlan.
    static func cleanTitle(_ original: String) -> String {
        let collapsed = original.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        let dotted = !collapsed.contains(" ")
        // Karakterenként cserél, így a pozíciók a két szövegben megegyeznek.
        let name = String(collapsed.map { $0 == " " || $0 == "_" ? "." : $0 })
        var cut = tailStart(in: name)
        if cut == nil, dotted, let r = find("(?<=(?:19|20)[0-9]{2}\\.)(?:\(vagueTag))", in: name) { cut = r.lowerBound }
        guard let cut else { return original }

        var title = String(collapsed.prefix(name.distance(from: name.startIndex, to: cut)))
        if dotted { title = title.replacingOccurrences(of: "[._]+", with: " ", options: .regularExpression) }
        func trim() {
            title = title.replacingOccurrences(of: "(?:[\\s\\-_(\\[{|,+/&]|\\(\\s*\\)|\\[\\s*\\])+$", with: "", options: .regularExpression)
        }
        trim()
        // A levágás félbehagyhat egy zárójelet: "Cím (1999 1080p)" → "Cím (1999".
        for (open, close) in [("(", ")"), ("[", "]")] {
            if let i = title.range(of: open, options: .backwards), !title[i.upperBound...].contains(close) {
                title.replaceSubrange(i, with: " ")
            }
        }
        title = title.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        trim()
        // A végén álló, zárójel nélküli megjelenési év zárójelbe kerül; a jövőbeli szám (2049) a cím része.
        if let r = title.range(of: "[\\s\\-,]+(?:19|20)[0-9]{2}$", options: .regularExpression),
           let y = Int(title.suffix(4)), isPastYear(y),
           title[r].first?.isWhitespace == true || title[r].first == "," {
            title = title[..<r.lowerBound] + " (\(y))"
        }
        return title.contains { $0.isLetter || $0.isNumber } ? title : original
    }

    public static func badges(name: String, type: String) -> [Badge] {
        let tags = tagPart(of: name)
        var out: [Badge] = []
        func has(_ pattern: String) -> Bool { find(pattern, in: tags) != nil }
        func add(_ kind: Badge.Kind, _ text: String) { out.append(Badge(kind: kind, text: text)) }
        /// Az első illeszkedő mintát veszi, ezért a pontosabb minták állnak elöl.
        func addFirst(_ kind: Badge.Kind, _ options: [(String, String)]) {
            if let hit = options.first(where: { has($0.0) }) { add(kind, hit.1) }
        }

        if type.hasSuffix("_hun") || has("(?i:HUN|HUNGARIAN)") {
            add(.hungarian, "Magyar")
            if has("(?i:ENG|ENGLISH|MULTI)") { add(.foreign, "Angol vagy többnyelvű") }
        } else if languageTypes.contains(type) {
            add(.foreign, "Idegen nyelvű")
        }

        if let r = find(episode, in: tags) { add(.episode, tags[r].uppercased()) }
        if let r = find(resolution, in: tags) {
            let text = tags[r].lowercased()
            add(.resolution, text == "2160p" ? "4K" : text)
        } else if has("(?i:4K)") {
            add(.resolution, "4K")
        }

        addFirst(.hdr, [("(?i:HDR10(?:\\+|P|PLUS))", "HDR10+"), ("(?i:HDR10)", "HDR10"), ("(?i:HDR)", "HDR")])
        if has("HLG") { add(.hdr, "HLG") }
        if has("(?:DV|(?i:DoVi|Dolby\\.?Vision))") { add(.hdr, "Dolby Vision") }

        addFirst(.source, sources)
        if has("(?i:REMUX)") { add(.source, "Remux") }
        addFirst(.disc, ["25", "50", "66", "100"].map { ("(?i:BD-?\($0))", "BD\($0)") })

        let codecs = codecBadges(tags)
        if has("(?i:Atmos)") || has("DDPA" + channels) {
            // Ha nincs mellette más formátum, a csatornaszám az Atmoshoz tartozik.
            let ch = codecs.isEmpty ? channelCount("(?i:Atmos)", in: tags) : nil
            add(.audio, ["Atmos", ch].compactMap { $0 }.joined(separator: " "))
        }
        out += codecs

        addFirst(.service, services)
        return out
    }

    /// Az évad vagy évadtartomány ("S01-S03" → 1...3).
    static func seasons(in name: String) -> ClosedRange<Int>? {
        let tags = tagPart(of: name)
        guard let r = find(episode, in: tags) else { return nil }
        let numbers = tags[r].uppercased().split(separator: "S").compactMap { Int($0.prefix(2)) }
        guard let a = numbers.first, let b = numbers.last else { return nil }
        return min(a, b)...max(a, b)
    }

    /// A rész vagy részek száma ("S01E03E04" → 3...4); teljes évadnál nil.
    static func episodes(in name: String) -> ClosedRange<Int>? {
        let tags = tagPart(of: name)
        guard let r = find(episode, in: tags) else { return nil }
        let numbers = tags[r].uppercased().split(separator: "E").dropFirst().compactMap { Int($0.prefix { $0.isNumber }) }
        guard let a = numbers.min(), let b = numbers.max() else { return nil }
        return a...b
    }

    /// A név végén álló csapat ("…x264-CSAPAT").
    static func group(of name: String) -> String? {
        let name = normalize(name).replacingOccurrences(of: "(?i)\\.(?:srt|ass|ssa|sub|idx|vtt|zip|mkv|mp4|avi)$", with: "", options: .regularExpression)
        guard looksLikeRelease(name),
              name.range(of: "(?i)(?:WEB-DL|WEB-Rip|DVD-Rip|Blu-Ray|DTS-HD|DTS-X|AC-3|-Remux|-HUN|-ENG|-S[0-9]{2}|-E[0-9]{1,3})$", options: .regularExpression) == nil,
              let r = name.range(of: "-[A-Za-z0-9]+(?:\\[[^\\]]*\\])?$", options: .regularExpression) else { return nil }
        let g = name[r].dropFirst().prefix { $0 != "[" }
        return g.isEmpty ? nil : g.uppercased()
    }

    // MARK: - Minták

    private static let year = "(?:19|20)[0-9]{2}"
    private static let episode = "(?i:S[0-9]{2}(?:-?S[0-9]{2}|E[0-9]{1,3}(?:-?E[0-9]{1,3})*)?)"
    private static let resolution = "(?i:(?:2160|1080|720|576|480)p|1080i)"
    private static let channels = "(?:\\.?([1-9]\\.[0-2]))?"

    private static let sources = [
        ("(?i:WEB[-.]?DL)", "WEB-DL"), ("(?i:WEB-?Rip)", "WEBRip"), ("(?i:BDRip|BRRip)", "BDRip"),
        ("(?i:Blu-?Ray)", "BluRay"), ("(?i:HDTV)", "HDTV"), ("(?i:DVD-?Rip)", "DVDRip"), ("WEB", "WEB"),
    ]

    /// A MAX gyakori szó, ezért csak közvetlenül a WEB előtt számít szolgáltatásnak.
    private static let services = [
        ("AMZN", "Amazon"), ("ATVP", "Apple TV+"), ("NF", "Netflix"), ("DSNP", "Disney+"),
        ("(?:HMAX|MAX(?=\\.WEB))", "HBO Max"), ("SKST", "SkyShowtime"), ("PMTP", "Paramount+"),
        ("HULU", "Hulu"), ("PCOK", "Peacock"),
    ]

    /// Önmagában is egyértelmű technikai jelölés, ez címben nem fordul elő.
    private static let certainTag = [
        resolution, "(?i:4K|UHD)", "(?i:S[0-9]{2}E[0-9]{1,3}(?:-?E[0-9]{1,3})*)",
        "(?i:WEB[-.]?DL|WEB-?Rip|BDRip|BRRip|Blu-?Ray|HDTV|HDRip|DVD-?Rip|DVD[59])", "MAX\\.WEB",
        "HDR|(?i:HDR10(?:\\+|P|PLUS)?|DoVi|Dolby\\.?Vision)",
        "(?i:[xh]\\.?26[45]|HEVC|AVC|XviD|DivX)", "(?i:BD-?(?:25|50|66|100))",
        "(?i:TrueHD|DTS(?:[-:.]?X|[-.]?HD(?:[-.]?MA)?)?|E?-?AC-?3|AAC|FLAC)" + channels,
        "(?:DDPA?|DD\\+?)\\.?[1-9]\\.[0-2]|DDPA?",
        "AMZN|ATVP|DSNP|HMAX|SKST|PMTP|PCOK",
    ].joined(separator: "|")

    /// Címben is előforduló szavak: csak közvetlenül egy egyértelmű jelölés előtt számítanak.
    private static let vagueTag = "(?i:REMUX|MULTI|Atmos|10-?bit)|HUN|hun|ENG|eng|WEB|NF|HULU|DV|HLG"

    private static let languageTypes = Set(
        Category.groups.filter { ["Film", "Sorozat", "Zene", "Könyv"].contains($0.name) }.flatMap(\.types))

    private static func codecBadges(_ tags: String) -> [Badge] {
        // Családonként a legpontosabb egyezés jelenik meg.
        let families: [[(String, String)]] = [
            [("(?i:TrueHD(?:\\.?Atmos)?)", "TrueHD")],
            [("(?i:DTS[-:.]?X)", "DTS:X"), ("(?i:DTS[-.]?HD[-.]?MA)", "DTS-HD MA"), ("(?i:DTS)", "DTS")],
            [("(?:DDPA?|DD\\+|(?i:E-?AC-?3))(?i:\\.?Atmos)?", "DDP")],
            [("(?<!E-)(?:DD|(?i:AC-?3))(?!\\+)", "DD")],
            [("(?i:AAC)", "AAC")],
            [("(?i:FLAC)", "FLAC")],
        ]
        return families.compactMap { family in
            guard let hit = family.first(where: { find($0.0 + channels, in: tags) != nil }) else { return nil }
            let text = [hit.1, channelCount(hit.0, in: tags)].compactMap { $0 }.joined(separator: " ")
            return Badge(kind: .audio, text: text)
        }
    }

    // MARK: - Segédek

    private static func normalize(_ name: String) -> String {
        name.replacingOccurrences(of: "[\\s_]+", with: ".", options: .regularExpression)
    }

    /// A cím és a végén álló -CSOPORT nélküli rész, hogy a film címének szavai ne számítsanak jelölésnek.
    static func tagPart(of name: String) -> String {
        let name = normalize(name)
        let tag = tagStart(in: name)
        // Több évszámnál ("2001...1968") az utolsó a megjelenés éve.
        let lastYear = matches(year, in: name).last { tag == nil || $0.lowerBound < tag! }
        guard let start = lastYear?.upperBound ?? tag else { return "" }
        let tail = String(name[start...])
        guard tail.range(of: "(?i)(?:WEB-DL|WEB-Rip|DVD-Rip|Blu-Ray|DTS-HD|DTS-X|AC-3|-Remux|-HUN|-ENG|-S[0-9]{2}|-E[0-9]{1,3})$",
                         options: .regularExpression) == nil else { return tail }
        return tail.replacingOccurrences(of: "-[^-.]+$", with: "", options: .regularExpression)
    }

    private static func tagStart(in name: String) -> String.Index? {
        [find(episode, in: name)?.lowerBound, tailStart(in: name)].compactMap { $0 }.min()
    }

    /// A technikai rész kezdete; nil, ha a névben nincs egyértelmű jelölés.
    private static func tailStart(in name: String) -> String.Index? {
        guard let first = find(certainTag, in: name)?.lowerBound else { return nil }
        // Az évad önmagában kétes ("Galaxy S24"), egyértelmű jelölés előtt viszont már az.
        var start = min(first, find(episode, in: name)?.lowerBound ?? first)
        while let r = name[..<start].range(of: "(?<![\\p{L}\\p{N}])(?:\(vagueTag))[^\\p{L}\\p{N}]+$", options: .regularExpression),
              name[..<r.lowerBound].contains(where: { $0.isLetter || $0.isNumber }) {
            start = r.lowerBound
        }
        return start
    }

    private static func channelCount(_ pattern: String, in s: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: bounded(pattern + channels)) else { return nil }
        return re.matches(in: s, range: NSRange(s.startIndex..., in: s)).lazy
            .compactMap { Range($0.range(at: 1), in: s) }.first.map { String(s[$0]) }
    }

    private static func bounded(_ pattern: String) -> String {
        "(?<![\\p{L}\\p{N}])(?:\(pattern))(?![\\p{L}\\p{N}])"
    }

    private static func matches(_ pattern: String, in s: String) -> [Range<String.Index>] {
        guard let re = try? NSRegularExpression(pattern: bounded(pattern)) else { return [] }
        return re.matches(in: s, range: NSRange(s.startIndex..., in: s)).compactMap { Range($0.range, in: s) }
    }

    private static func find(_ pattern: String, in s: String) -> Range<String.Index>? {
        matches(pattern, in: s).first
    }
}
