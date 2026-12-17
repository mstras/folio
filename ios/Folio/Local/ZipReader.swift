import Foundation
import Compression

/// Minimal read-only ZIP reader (stored and deflate entries, ZIP64 sizes) for EPUB and CBZ files.
/// The file is memory-mapped, so large comics don't load into RAM all at once.
struct ZipReader {
    struct Entry: Hashable {
        let name: String
        let method: Int
        let compressedSize: Int
        let size: Int
        let localOffset: Int
        var isDirectory: Bool { name.hasSuffix("/") }
    }

    let data: Data
    let entries: [Entry]
    private let byName: [String: Entry]
    private let byLowerName: [String: Entry]

    init(url: URL) throws { try self.init(data: Data(contentsOf: url, options: .alwaysMapped)) }

    init(data: Data) throws {
        self.data = data
        let bytes = ByteReader(data: data)
        let n = data.count
        guard n >= 22 else { throw LocalError(422, "Not a ZIP file") }
        // End of central directory: scan back over a possible archive comment.
        var eocd = -1
        var i = n - 22
        let stop = max(0, n - 22 - 65535)
        while i >= stop { if bytes.u32(i) == 0x06054b50 { eocd = i; break }; i -= 1 }
        guard eocd >= 0 else { throw LocalError(422, "Not a ZIP file (no central directory)") }
        var count = bytes.u16(eocd + 10)
        var cdOffset = bytes.u32(eocd + 16)
        if (count == 0xFFFF || cdOffset == 0xFFFF_FFFF), eocd >= 20, bytes.u32(eocd - 20) == 0x07064b50 {
            let z = bytes.u64(eocd - 20 + 8)
            if z + 56 <= n, bytes.u32(z) == 0x06064b50 { count = bytes.u64(z + 32); cdOffset = bytes.u64(z + 48) }
        }
        var list: [Entry] = []
        var p = cdOffset
        for _ in 0..<count {
            guard p + 46 <= n, bytes.u32(p) == 0x02014b50 else { break }
            let flags = bytes.u16(p + 8)
            let method = bytes.u16(p + 10)
            var csize = bytes.u32(p + 20)
            var usize = bytes.u32(p + 24)
            let nameLen = bytes.u16(p + 28), extraLen = bytes.u16(p + 30), commentLen = bytes.u16(p + 32)
            var local = bytes.u32(p + 42)
            let nameData = data.subdata(in: (data.startIndex + p + 46)..<(data.startIndex + p + 46 + nameLen))
            let name = (flags & 0x800) != 0 ? String(decoding: nameData, as: UTF8.self)
                : (String(data: nameData, encoding: .utf8) ?? String(data: nameData, encoding: .isoLatin1) ?? "")
            // ZIP64 extra field: values appear only for fields that are 0xFFFFFFFF, in this order.
            var e = p + 46 + nameLen
            let eEnd = e + extraLen
            while e + 4 <= eEnd {
                let id = bytes.u16(e), size = bytes.u16(e + 2)
                if id == 0x0001 {
                    var q = e + 4
                    if usize == 0xFFFF_FFFF { usize = bytes.u64(q); q += 8 }
                    if csize == 0xFFFF_FFFF { csize = bytes.u64(q); q += 8 }
                    if local == 0xFFFF_FFFF { local = bytes.u64(q) }
                }
                e += 4 + size
            }
            list.append(Entry(name: name, method: method, compressedSize: csize, size: usize, localOffset: local))
            p += 46 + nameLen + extraLen + commentLen
        }
        entries = list
        byName = Dictionary(list.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        byLowerName = Dictionary(list.map { ($0.name.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
    }

    func entry(_ name: String) -> Entry? { byName[name] ?? byLowerName[name.lowercased()] }

    func read(_ e: Entry) throws -> Data {
        let bytes = ByteReader(data: data)
        let h = e.localOffset
        guard h + 30 <= data.count, bytes.u32(h) == 0x04034b50 else { throw LocalError(422, "Damaged ZIP entry: \(e.name)") }
        let start = h + 30 + bytes.u16(h + 26) + bytes.u16(h + 28)
        guard start + e.compressedSize <= data.count else { throw LocalError(422, "Damaged ZIP entry: \(e.name)") }
        let raw = data.subdata(in: (data.startIndex + start)..<(data.startIndex + start + e.compressedSize))
        switch e.method {
        case 0: return raw
        case 8: return try Self.inflate(raw, size: e.size)
        default: throw LocalError(422, "Unsupported compression in \(e.name)")
        }
    }

    func read(_ name: String) throws -> Data {
        guard let e = entry(name) else { throw LocalError(404, "\(name) is missing from the archive") }
        return try read(e)
    }

    /// Text of an entry, or "" when it is missing.
    func string(_ name: String) -> String {
        guard let d = try? read(name) else { return "" }
        return String(data: d, encoding: .utf8) ?? String(data: d, encoding: .isoLatin1) ?? ""
    }

    static func inflate(_ src: Data, size: Int) throws -> Data {
        if size == 0 { return Data() }
        var out = Data(count: size)
        let written = out.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) -> Int in
            src.withUnsafeBytes { (s: UnsafeRawBufferPointer) -> Int in
                guard let d = dst.bindMemory(to: UInt8.self).baseAddress, let sp = s.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                // COMPRESSION_ZLIB is raw DEFLATE (RFC 1951), which is what ZIP stores.
                return compression_decode_buffer(d, size, sp, src.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == size else { throw LocalError(422, "Couldn't decompress a file in the archive") }
        return out
    }
}

private struct ByteReader {
    let data: Data
    func u8(_ o: Int) -> Int { Int(data[data.startIndex + o]) }
    func u16(_ o: Int) -> Int { u8(o) | u8(o + 1) << 8 }
    func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }
    func u64(_ o: Int) -> Int { u32(o) | u32(o + 4) << 32 }
}
