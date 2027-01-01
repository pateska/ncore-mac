import Compression
import Foundation

public enum SubtitleFileError: LocalizedError, Equatable {
    case damaged, tooLarge, empty, folder, write
    public var errorDescription: String? {
        switch self {
        case .damaged: "A letöltött fájl sérült, vagy ismeretlen formátumú."
        case .tooLarge: "A letöltött csomag gyanúsan nagy, ezért nem bontottam ki."
        case .empty: "A letöltött csomagban nincs felirat."
        case .folder: "A feliratok mappája nem érhető el. A Beállításokban választhatsz másikat."
        case .write: "A feliratot nem sikerült elmenteni."
        }
    }
}

/// Meddig bonthat ki egy csomagot, mielőtt gyanúsnak számít.
struct ZipLimits {
    var entries: Int
    var files: Int
    /// A kibontott méret összesen.
    var size: Int
}

/// A letöltött feliratok kibontása a memóriában és mentése. Csak feliratfájl kerülhet a lemezre.
public enum SubtitleArchive {
    public struct Item: Equatable, Sendable {
        public var name: String
        public var data: Data
        public init(name: String, data: Data) { (self.name, self.data) = (name, data) }
    }

    static let extensions: Set<String> = ["srt", "ass", "ssa", "sub", "idx", "vtt"]
    public static let downloadLimit = 30 << 20
    static let entryLimit = 2000, fileLimit = 300, sizeLimit = 60 << 20

    /// Zipből a benne lévő feliratok, különben maga a fájl. A `name` az egyetlen fájl neve.
    public static func items(_ data: Data, name: String) throws -> [Item] {
        guard data.count <= downloadLimit else { throw SubtitleFileError.tooLarge }
        if data.starts(with: [0x50, 0x4B]) {
            let items = try unzip(data)
            guard !items.isEmpty else { throw SubtitleFileError.empty }
            return items
        }
        return [Item(name: try plainName(data, name), data: data)]
    }

    /// Egy csomagolatlan felirat neve; a kiterjesztés hiányában a tartalomból derül ki.
    private static func plainName(_ data: Data, _ name: String) throws -> String {
        let head = String(decoding: data.prefix(4096), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines.union(["\u{FEFF}"]))
        guard !data.isEmpty, !head.hasPrefix("<"), !head.hasPrefix("{\""), !data.starts(with: Array("Rar!".utf8)) else { throw SubtitleFileError.damaged }
        if let safe = safeName(name) { return safe }
        let ext: String? = head.hasPrefix("WEBVTT") ? "vtt" : head.hasPrefix("[Script Info]") ? "ass" : head.contains("-->") ? "srt" : nil
        guard let ext else { throw SubtitleFileError.damaged }
        return safeName("\(name).\(ext)") ?? "felirat.\(ext)"
    }

    /// Az útvonalból csak az utolsó rész marad, veszélyes jelek nélkül; nil, ha nem felirat.
    static func safeName(_ path: String) -> String? {
        guard let last = path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) else { return nil }
        let bad = CharacterSet.controlCharacters.union(.illegalCharacters).union(.newlines).union(CharacterSet(charactersIn: ":/\\\0\u{202A}\u{202B}\u{202C}\u{202D}\u{202E}\u{2066}\u{2067}\u{2068}\u{2069}"))
        let clean = last.components(separatedBy: bad).joined(separator: "_")
        guard let dot = clean.lastIndex(of: ".") else { return nil }
        let ext = clean[clean.index(after: dot)...].lowercased()
        // A „._” kezdetű fájl macOS-metaadat, nem felirat.
        guard extensions.contains(ext), !clean.hasPrefix("._") else { return nil }
        var stem = String(clean[..<dot]).trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        // A fájlrendszer 255 bájtot enged; a sorszámnak is kell hely.
        while stem.decomposedStringWithCanonicalMapping.utf8.count > 200 { stem.removeLast() }
        return "\(stem.isEmpty ? "felirat" : stem).\(ext)"
    }

    /// Meglévő fájlt nem ír felül: sorszámot tesz a névbe. Az összetartozó .idx és .sub közös nevet kap.
    public static func save(_ items: [Item], to folder: URL) throws -> [URL] {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue else { throw SubtitleFileError.folder }
        var groups: [(stem: String, items: [(ext: String, data: Data)])] = []
        for i in items {
            guard let name = safeName(i.name) else { continue }
            let ext = (name as NSString).pathExtension, stem = (name as NSString).deletingPathExtension
            if let g = groups.firstIndex(where: { $0.stem.lowercased() == stem.lowercased() && !$0.items.contains { $0.ext == ext } }) {
                groups[g].items.append((ext, i.data))
            } else {
                groups.append((stem, [(ext, i.data)]))
            }
        }
        guard !groups.isEmpty else { throw SubtitleFileError.empty }
        var out: [URL] = []
        do {
            for g in groups { out += try write(g.stem, g.items, folder) }
        } catch {
            out.forEach { try? FileManager.default.removeItem(at: $0) }
            throw error
        }
        return out
    }

    private static func write(_ stem: String, _ items: [(ext: String, data: Data)], _ folder: URL) throws -> [URL] {
        next: for n in 1...999 {
            let urls = items.map { folder.appendingPathComponent(n == 1 ? "\(stem).\($0.ext)" : "\(stem) (\(n)).\($0.ext)", isDirectory: false) }
            var done: [URL] = []
            for (url, item) in zip(urls, items) {
                // Hibás hivatkozás helyére sem ír; a kizárólagos létrehozás a hivatkozást sem követi.
                do { try item.data.write(to: url, options: .withoutOverwriting) } catch {
                    done.forEach { try? FileManager.default.removeItem(at: $0) }
                    if (error as? CocoaError)?.code == .fileWriteFileExists { continue next }
                    throw SubtitleFileError.write
                }
                done.append(url)
            }
            return done
        }
        throw SubtitleFileError.write
    }

    // MARK: Zip

    /// Csak a szokásos, titkosítatlan zipet olvassa. Hivatkozást, mappát és más fájlt kihagy.
    static func unzip(_ archive: Data) throws -> [Item] {
        var items: [Item] = []
        try unzip(archive, limits: ZipLimits(entries: entryLimit, files: fileLimit, size: sizeLimit), name: safeName) { items.append($0) }
        return items
    }

    /// A `name` a bejegyzés útvonalából ad nevet, vagy nil-lel kihagyja. Egyszerre egy kibontott fájl van a memóriában.
    static func unzip(_ archive: Data, limits: ZipLimits, name accept: (String) -> String?, visit: (Item) throws -> Void) throws {
        let b = [UInt8](archive)
        func u16(_ i: Int) throws -> Int {
            guard i >= 0, i + 2 <= b.count else { throw SubtitleFileError.damaged }
            return Int(b[i]) | Int(b[i + 1]) << 8
        }
        func u32(_ i: Int) throws -> Int { try u16(i) | u16(i + 2) << 16 }
        // A könyvtár vége a fájl végén áll, utána legfeljebb egy megjegyzés lehet.
        guard b.count >= 22, let end = try stride(from: b.count - 22, through: max(0, b.count - 22 - 65535), by: -1).first(where: { try u32($0) == 0x06054B50 }) else {
            throw SubtitleFileError.damaged
        }
        let count = try u16(end + 10)
        guard count <= limits.entries else { throw SubtitleFileError.tooLarge }
        var at = try u32(end + 16), files = 0, total = 0
        for _ in 0..<count {
            guard try u32(at) == 0x02014B50 else { throw SubtitleFileError.damaged }
            let system = try u16(at + 4) >> 8, flags = try u16(at + 8), method = try u16(at + 10), crc = try u32(at + 16)
            let packed = try u32(at + 20), size = try u32(at + 24), nameLength = try u16(at + 28)
            let extra = try u16(at + 30), comment = try u16(at + 32), mode = try u32(at + 38) >> 16, header = try u32(at + 42)
            guard at + 46 + nameLength <= b.count else { throw SubtitleFileError.damaged }
            let raw = Data(b[(at + 46)..<(at + 46 + nameLength)])
            at += 46 + nameLength + extra + comment
            let type = mode & 0xF000
            // Unixos bejegyzésnél csak a közönséges fájl jó; a hivatkozás kimarad.
            if [3, 19].contains(system), type != 0, type != 0x8000 { continue }
            guard let name = accept(decode(raw)) else { continue }
            guard flags & 1 == 0, method == 0 || method == 8 else { throw SubtitleFileError.damaged }
            total += size
            files += 1
            guard size <= limits.size, total <= limits.size, files <= limits.files else { throw SubtitleFileError.tooLarge }
            guard try u32(header) == 0x04034B50 else { throw SubtitleFileError.damaged }
            let start = header + 30 + (try u16(header + 26)) + (try u16(header + 28))
            guard start + packed <= b.count else { throw SubtitleFileError.damaged }
            let body = Array(b[start..<(start + packed)])
            let data: Data
            if method == 0 {
                guard packed == size else { throw SubtitleFileError.damaged }
                data = Data(body)
            } else {
                data = try inflate(body, size)
            }
            guard crc32(data) == UInt32(crc) else { throw SubtitleFileError.damaged }
            try visit(Item(name: name, data: data))
        }
    }

    /// A jelzett méretnél egy bájttal nagyobb helyre bont, így a hazug méret kiderül, de a memóriát nem töltheti meg.
    private static func inflate(_ body: [UInt8], _ size: Int) throws -> Data {
        guard size > 0 else { return Data() }
        guard !body.isEmpty else { throw SubtitleFileError.damaged }
        var out = [UInt8](repeating: 0, count: size + 1)
        let n = compression_decode_buffer(&out, out.count, body, body.count, nil, COMPRESSION_ZLIB)
        guard n == size else { throw n > size ? SubtitleFileError.tooLarge : .damaged }
        return Data(out[..<n])
    }

    private static func decode(_ raw: Data) -> String {
        if let s = String(data: raw, encoding: .utf8) { return s }
        // A régi zipek nevei többnyire DOS-kódlapúak; a magyar betűk a 852-esben vannak.
        let latin2 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosLatin2.rawValue)))
        return String(data: raw, encoding: latin2) ?? String(decoding: raw, as: UTF8.self)
    }

    private static let table: [UInt32] = (0..<256).map { i in (0..<8).reduce(UInt32(i)) { c, _ in c & 1 == 1 ? 0xEDB88320 ^ (c >> 1) : c >> 1 } }
    static func crc32(_ data: Data) -> UInt32 { ~data.reduce(~UInt32(0)) { table[Int(($0 ^ UInt32($1)) & 0xFF)] ^ ($0 >> 8) } }
}
