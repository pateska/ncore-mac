import XCTest
@testable import NCoreKit

final class ReleaseInfoTests: XCTestCase {
    private func badges(_ name: String, _ type: String = "") -> [String] {
        ReleaseInfo.badges(name: name, type: type).map(\.text)
    }

    func testFullNames() {
        let samples: [(String, String, [String])] = [
            ("Dune.Part.Two.2024.2160p.AMZN.WEB-DL.DDP5.1.Atmos.DV.HDR10+.H.265.HUN.ENG-GRP", "hd_hun",
             ["Magyar", "Angol vagy többnyelvű", "4K", "HDR10+", "Dolby Vision", "WEB-DL", "Atmos", "DDP 5.1", "Amazon"]),
            ("Severance.S02E05.1080p.ATVP.WEB-DL.DDPA5.1.H.264-GRP", "hdser",
             ["Idegen nyelvű", "S02E05", "1080p", "WEB-DL", "Atmos", "DDP 5.1", "Apple TV+"]),
            ("Dark.S01.720p.NF.WEBRip.DD5.1.x264.HUN-GRP", "hdser_hun",
             ["Magyar", "S01", "720p", "WEBRip", "DD 5.1", "Netflix"]),
            ("Oppenheimer.2023.2160p.UHD.BluRay.REMUX.Dolby.Vision.HDR.DTS-HD.MA.5.1.HEVC-GRP", "hd",
             ["Idegen nyelvű", "4K", "HDR", "Dolby Vision", "BluRay", "Remux", "DTS-HD MA 5.1"]),
            ("Heat.1995.1080p.Blu-Ray.TrueHD.Atmos.7.1.BD50-GRP", "hd",
             ["Idegen nyelvű", "1080p", "BluRay", "BD50", "Atmos", "TrueHD 7.1"]),
            ("Film_2005_HUN_DVDRip_AC3-GRP", "xvid_hun", ["Magyar", "DVDRip", "DD"]),
            ("Show.S01E01.1080p.MAX.WEB-DL.DD+2.0.H.264-GRP", "hdser",
             ["Idegen nyelvű", "S01E01", "1080p", "WEB-DL", "DDP 2.0", "HBO Max"]),
        ]
        for (name, type, expected) in samples { XCTAssertEqual(badges(name, type), expected, name) }
    }

    func testTitleWordsAndGroupDoNotMatch() {
        XCTAssertEqual(badges("Max.2015.720p-NF"), ["720p"])
        XCTAssertEqual(badges("NF.DV.HUN.WEB.2017.1080p.BluRay.x264-HDR"), ["1080p", "BluRay"])
        XCTAssertEqual(badges("2001.NF.Odyssey.1968.1080p-X"), ["1080p"])
        XCTAssertEqual(badges("Show.S01E02.Mad.Max.720p.HDTV-X"), ["S01E02", "720p", "HDTV"])
        XCTAssertEqual(badges("Film.2020.HDRip-X"), [])
        XCTAssertEqual(badges("Atmos Max HUN"), [])
    }

    func testVariants() {
        XCTAssertEqual(badges("A.2020.1080p.WEB-DL"), ["1080p", "WEB-DL"])
        XCTAssertEqual(badges("A.2020.1080p.WEB.H264-X"), ["1080p", "WEB"])
        XCTAssertEqual(badges("A.2020.1080p.DTS-X.7.1-X"), ["1080p", "DTS:X 7.1"])
        XCTAssertEqual(badges("A.2020.1080p.DTS-x264-X"), ["1080p", "DTS"])
        XCTAssertEqual(badges("A.2020.1080p.E-AC-3.5.1-X"), ["1080p", "DDP 5.1"])
        XCTAssertEqual(badges("A.S01-S03.1080i.HLG.AAC2.0.FLAC-X"), ["S01-S03", "1080i", "HLG", "AAC 2.0", "FLAC"])
        XCTAssertEqual(badges("A.2020.2160p.DoVi.HDR10.BD100-X"), ["4K", "HDR10", "Dolby Vision", "BD100"])
    }

    func testLanguageByType() {
        XCTAssertEqual(badges("Valami", "ebook_hun"), ["Magyar"])
        XCTAssertEqual(badges("Something", "mp3"), ["Idegen nyelvű"])
        XCTAssertEqual(badges("Something", "game_iso"), [])
    }

    func testCleanTitle() {
        let samples = [
            ("Eredeti cím 1080p remux", "Eredeti cím"),
            ("Eredeti cím Remux 1080p", "Eredeti cím"),
            ("Eredeti cím (1999) 1080p BluRay", "Eredeti cím (1999)"),
            ("Eredeti cím 1999 HUN Remux 1080p", "Eredeti cím (1999)"),
            ("Eredeti cím (1999, 1080p, HUN)", "Eredeti cím (1999)"),
            ("Eredeti cím (1999) [HUN-ENG] [1080p]", "Eredeti cím (1999)"),
            ("Eredeti cím - (1080p)", "Eredeti cím"),
            ("Eredeti cím [HUN/ENG 2160p DV HDR]", "Eredeti cím"),
            ("Eredeti cím (rendezői változat) 1080p", "Eredeti cím (rendezői változat)"),
            ("Eredeti cím NF WEB-DL 1080p", "Eredeti cím"),
            ("Eredeti cím 4K remux", "Eredeti cím"),
            ("Eredeti cím H 264 DDP5.1", "Eredeti cím"),
            ("Sorozat S02E05 1080p WEB-DL", "Sorozat"),
            ("Sorozat S02 HUN 720p", "Sorozat"),
            ("Dr. Szöszi 1080p", "Dr. Szöszi"),
            ("Előadó - Album (2020) FLAC", "Előadó - Album (2020)"),
            ("Film_2005_HUN_DVDRip_AC3-GRP", "Film (2005)"),
            ("Film.2020.HUN-GRP", "Film (2020)"),
            ("Dark.S01.720p.NF.WEBRip-GRP", "Dark"),
            // A kétes szavak a cím részei maradnak.
            ("Mad Max 1080p", "Mad Max"), ("Max 1080p BluRay", "Max"), ("It 1080p", "It"),
            ("Attila the Hun 1080p", "Attila the Hun"), ("The Web 720p", "The Web"),
            ("Remux 1080p", "Remux"), ("NF 1080p", "NF"),
            ("1917 1080p", "1917"), ("Blade Runner 2049 1080p", "Blade Runner 2049"),
            ("Blade Runner 2049 (2017) 1080p", "Blade Runner 2049 (2017)"),
            ("2001: A Space Odyssey 2160p remux", "2001: A Space Odyssey"),
        ]
        for (name, expected) in samples { XCTAssertEqual(ReleaseInfo.cleanTitle(name), expected, name) }
        for plain in ["1917", "Blade Runner 2049", "2001: A Space Odyssey", "Mad Max", "It", "NF", "The Web", "Remux",
                      "Eredeti cím HUN", "Eredeti cím (1999)", "Samsung Galaxy S24 kézikönyv", "1080p", "Office.2021.v16.0.1", ""] {
            XCTAssertEqual(ReleaseInfo.cleanTitle(plain), plain)
        }
    }

    func testBadgesInSpacedNames() {
        XCTAssertEqual(badges("Eredeti cím 1080p remux"), ["1080p", "Remux"])
        XCTAssertEqual(badges("Eredeti cím 1080p-remux"), ["1080p", "Remux"])
        XCTAssertEqual(badges("Eredeti cím Remux 1080p"), ["1080p", "Remux"])
        XCTAssertEqual(badges("Eredeti cím [HUN-ENG] (2160p DV HDR)"),
                       ["Magyar", "Angol vagy többnyelvű", "4K", "HDR", "Dolby Vision"])
        XCTAssertEqual(badges("Eredeti cím 4K remux DTS-HD MA 5.1"), ["4K", "Remux", "DTS-HD MA 5.1"])
        XCTAssertEqual(badges("Eredeti cím BluRay DTS"), ["BluRay", "DTS"])
        XCTAssertEqual(badges("Mad Max 1080p"), ["1080p"])
        XCTAssertEqual(badges("Remux 1080p"), ["1080p"])
        XCTAssertEqual(badges("Blade Runner 2049"), [])
    }

    func testHeadlineYear() {
        let samples: [(String, String, String, Int?)] = [
            ("Dune.Part.Two.2024.2160p.WEB-DL-X", "Dűne: Második rész", "Dűne: Második rész", 2024),
            ("Dune.Part.Two.2024.2160p.WEB-DL-X", "", "Dune Part Two", 2024),
            ("Original name 1999 1080p remux", "Eredeti cím", "Eredeti cím", 1999),
            ("Original name (1999) 1080p", "", "Original name", 1999),
            ("Original name 1080p remux (1999)", "Eredeti cím", "Eredeti cím", 1999),
            ("Film.2020.HUN-GRP", "Magyar cím", "Magyar cím", 2020),
            ("1917.2019.1080p", "", "1917", 2019),
            ("1917.2019.1080p", "1917", "1917", 2019),
            ("2001.A.Space.Odyssey.1968.1080p-X", "2001: Űrodüsszeia", "2001: Űrodüsszeia", 1968),
            ("Blade.Runner.2049.2017.1080p-X", "Szárnyas fejvadász 2049", "Szárnyas fejvadász 2049", 2017),
            ("Dark.S01.2017.1080p-X", "Sötétség", "Sötétség", 2017),
            ("Dark.2017.S01.1080p-X", "Sötétség", "Sötétség", 2017),
            // Nem íródik ki kétszer.
            ("Dune.2024.1080p-X", "Dűne (2024)", "Dűne", 2024),
            ("Dune.2024.1080p-X", "Dűne 2024 (bővített)", "Dűne 2024 (bővített)", nil),
            ("Eredeti cím (1999)", "", "Eredeti cím", 1999),
            // Nincs külön év a névben.
            ("Dark.S01.1080p-X", "Sötétség", "Sötétség", nil),
            ("1917", "", "1917", nil),
            ("1917 1080p", "", "1917", nil),
            ("1917.1080p-X", "1917", "1917", nil),
            ("Blade Runner 2049", "", "Blade Runner 2049", nil),
            ("Blade Runner 2049 1080p", "", "Blade Runner 2049", nil),
            ("Blade.Runner.2049.1080p-X", "Szárnyas fejvadász", "Szárnyas fejvadász", nil),
            ("2001: A Space Odyssey", "", "2001: A Space Odyssey", nil),
        ]
        for (name, alt, title, year) in samples {
            let h = ReleaseInfo.headline(title: name, altTitle: alt)
            XCTAssertEqual(h.title, title, name)
            XCTAssertEqual(h.year, year, name)
        }
    }

    func testReadableTitle() {
        func title(_ t: String, _ alt: String) -> String { ReleaseInfo.headline(title: t, altTitle: alt).title }
        XCTAssertEqual(title("Dune.Part.Two.2024.1080p-X", "Dűne: Második rész"), "Dűne: Második rész")
        XCTAssertEqual(title("Dark_S01_HUN-X", "Sötétség"), "Sötétség")
        XCTAssertEqual(title("Film.WEB-DL-X", "Cím"), "Cím")
        XCTAssertEqual(title("Dune.Part.Two.2024.1080p-X", ""), "Dune Part Two")
        XCTAssertEqual(title("Original name 1080p remux", "Eredeti cím"), "Eredeti cím")
        XCTAssertEqual(title("Harcban élve BD25", "Homefront"), "Harcban élve")
        XCTAssertEqual(title("Harcban élve BD100", "Élet"), "Harcban élve")
        XCTAssertEqual(title("Kemence 1080p", "Furnace"), "Kemence")
        XCTAssertEqual(title("Harcban.élve.2013.BD25-X", "Homefront"), "Homefront")
        XCTAssertEqual(badges("Harcban élve BD25", "hd_hun"), ["Magyar", "BD25"])
        XCTAssertEqual(title("Original.2020.1080p-X", "Eredeti cím 1080p"), "Eredeti cím")
        XCTAssertEqual(title("1917", "1917 (film)"), "1917")
        XCTAssertEqual(title("Dűne: Második rész 2024", "Dune: Part Two"), "Dűne: Második rész 2024")
        XCTAssertEqual(title("Macbeth", "Macbeth tragédiája"), "Macbeth")
    }
}
