import Compression
import Foundation

/// Az IMDb napi pontszámai tömör, rendezett fájlban: fejléc, darabszám, azonosítók (4 bájt), pontszám×10 (1 bájt).
/// A fájl memóriába képezve marad, így egy lekérdezés néhány lépéses bináris keresés.
public struct Ratings: Sendable {
    private static let magic = Data("NCRAT1\0\0".utf8)
    private let data: Data
    public let count: Int

    public init?(file: URL) {
        guard let data = try? Data(contentsOf: file, options: .alwaysMapped), data.count >= 12,
              data.prefix(8) == Self.magic else { return nil }
        let n = Int(data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 8, as: UInt32.self) })
        guard data.count == 12 + n * 5 else { return nil }
        self.data = data
        count = n
    }

    public func score(_ imdbID: String) -> Double? {
        guard imdbID.hasPrefix("tt"), let id = UInt32(imdbID.dropFirst(2)) else { return nil }
        return data.withUnsafeBytes { raw in
            var lo = 0, hi = count
            while lo < hi {
                let mid = (lo + hi) / 2
                let v = raw.loadUnaligned(fromByteOffset: 12 + mid * 4, as: UInt32.self)
                if v == id {
                    let s = raw[12 + count * 4 + mid]
                    return s > 0 ? Double(s) / 10 : nil
                }
                if v < id { lo = mid + 1 } else { hi = mid }
            }
            return nil
        }
    }

    /// A letöltött .tsv.gz (vagy .tsv) feldolgozása. `minimum` alatt hibásnak veszi, és a régi fájl megmarad.
    public static func build(from source: URL, to target: URL, minimum: Int = 100_000) throws {
        let raw = try Data(contentsOf: source, options: .alwaysMapped)
        let tsv = try raw.starts(with: [0x1F, 0x8B]) ? gunzip(raw) : raw
        var rows: [(UInt32, UInt8)] = []
        rows.reserveCapacity(1_800_000)
        tsv.withUnsafeBytes { (b: UnsafeRawBufferPointer) in
            var i = 0
            while i < b.count {
                // tt0000001 \t 5.7 \t 2165 \n
                if i + 2 < b.count, b[i] == 0x74, b[i + 1] == 0x74 {
                    var j = i + 2, id: UInt32 = 0, ok = false
                    while j < b.count, b[j] >= 48, b[j] <= 57 {
                        id = id &* 10 &+ UInt32(b[j] - 48); j += 1; ok = true
                    }
                    if ok, j < b.count, b[j] == 9 {
                        j += 1
                        var tenths = 0, decimals = -1
                        while j < b.count, b[j] == 46 || (b[j] >= 48 && b[j] <= 57) {
                            if b[j] == 46 { decimals = 0 } else if decimals < 1 {
                                tenths = min(tenths * 10 + Int(b[j] - 48), 1000)
                                if decimals == 0 { decimals = 1 }
                            }
                            j += 1
                        }
                        if decimals < 1 { tenths *= 10 }
                        if tenths > 0, tenths <= 100 { rows.append((id, UInt8(tenths))) }
                    }
                }
                while i < b.count, b[i] != 10 { i += 1 }
                i += 1
            }
        }
        guard rows.count >= minimum else { throw NCoreError.badRatings }
        rows.sort { $0.0 < $1.0 }
        var out = magic
        out.reserveCapacity(12 + rows.count * 5)
        withUnsafeBytes(of: UInt32(rows.count)) { out.append(contentsOf: $0) }
        rows.map(\.0).withUnsafeBytes { out.append(contentsOf: $0) }
        out.append(contentsOf: rows.map(\.1))
        try out.write(to: target, options: .atomic)
    }

    static func gunzip(_ d: Data) throws -> Data {
        // A gzip fejléc után nyers deflate folyam jön, ezt a rendszer Compression kerete bontja ki.
        let b = [UInt8](d.prefix(4096))
        guard b.count > 18, b[2] == 8 else { throw NCoreError.badRatings }
        var p = 10
        if b[3] & 4 != 0 { p += 2 + Int(b[p]) + Int(b[p + 1]) << 8 }
        for flag in [UInt8(8), 16] where b[3] & flag != 0 {
            while p < b.count, b[p] != 0 { p += 1 }
            p += 1
        }
        if b[3] & 2 != 0 { p += 2 }
        guard p < d.count - 8 else { throw NCoreError.badRatings }
        let body = d.dropFirst(p).dropLast(8)
        var offset = body.startIndex
        let filter = try InputFilter(.decompress, using: .zlib) { (n: Int) -> Data? in
            guard offset < body.endIndex else { return nil }
            let end = min(offset + n, body.endIndex)
            defer { offset = end }
            return body[offset..<end]
        }
        var out = Data()
        while let chunk = try filter.readData(ofLength: 1 << 20), !chunk.isEmpty { out.append(chunk) }
        // Az utolsó 4 bájt az eredeti méret: a félbeszakadt letöltés itt bukik ki.
        let size = d.suffix(4).reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        guard UInt32(truncatingIfNeeded: out.count) == size else { throw NCoreError.badRatings }
        return out
    }
}
