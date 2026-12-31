import Foundation

/// Mennyire illik egy felirat a torrenthez. Az időzítés főleg a forráson és a változaton múlik,
/// az azonos csapat pedig szinte biztos egyezés.
public enum SubtitleMatch {
    public static let good = 40

    /// A legjobban illő név pontszáma.
    public static func score(release: String, candidates: [String]) -> Int {
        candidates.map { score(release, $0) }.max() ?? 0
    }

    static func score(_ release: String, _ candidate: String) -> Int {
        let a = Traits(release), b = Traits(candidate)
        if let x = a.seasons, let y = b.seasons, !x.overlaps(y) { return -100 }
        if let x = a.episodes, let y = b.episodes, !x.overlaps(y) { return -100 }
        var n = 0
        if let g = a.group, g == b.group { n += 40 }
        if let x = a.source, let y = b.source { n += x == y ? 30 : -30 }
        if let x = a.service, let y = b.service { n += x == y ? 10 : -10 }
        if let x = a.resolution, x == b.resolution { n += 5 }
        // Más változat időzítése elcsúszik, ezért az sosem jó egyezés. Rövid névből viszont nem derül ki a változat.
        if a.editions != b.editions, b.source != nil || !b.editions.isEmpty { n = min(n - 40, good - 1) } else if !a.editions.isEmpty, a.editions == b.editions { n += 10 }
        return n
    }

    private struct Traits {
        let seasons: ClosedRange<Int>?, episodes: ClosedRange<Int>?
        let group: String?, source: String?, service: String?, resolution: String?
        let editions: Set<String>

        init(_ name: String) {
            seasons = ReleaseInfo.seasons(in: name)
            episodes = ReleaseInfo.episodes(in: name)
            group = ReleaseInfo.group(of: name)
            let badges = ReleaseInfo.badges(name: name, type: "")
            func first(_ k: Badge.Kind) -> String? { badges.first { $0.kind == k }?.text }
            // Azonos forrásból készült változatok időzítése megegyezik.
            source = switch first(.source) {
            case "WEB-DL", "WEBRip", "WEB": "web"
            case "BluRay", "BDRip", "Remux": "bluray"
            case let other: other ?? (first(.disc) != nil ? "bluray" : nil)
            }
            service = first(.service)
            resolution = first(.resolution)
            editions = Set(Self.patterns.compactMap { name.range(of: "(?i)(?<![a-z0-9])(?:\($0.1))(?![a-z0-9])", options: .regularExpression) == nil ? nil : $0.0 })
        }

        private static let patterns = [
            ("extended", "extended"), ("director", "director'?s?[. _-]?cut|DC"), ("unrated", "unrated|uncut"), ("theatrical", "theatrical"),
            ("imax", "imax"), ("final", "final[. _-]?cut"), ("remastered", "remastered"),
        ]
    }
}
