import Compression
import Foundation

/// Reads a .zip without writing anything. It refuses any that is odd, rather than trying to make sense of it.
enum Zip {
    static func read(_ data: Data, limits: Limits = Limits()) throws -> [PluginFile] {
        let b = [UInt8](data)
        let broken = PlainError("That .zip is damaged, or not a .zip.")
        func number(_ at: Int, _ size: Int) throws -> Int {
            guard at >= 0, at + size <= b.count else { throw broken }
            return (0..<size).reduce(0) { $0 | Int(b[at + $1]) << ($1 * 8) }
        }
        // The list of contents is found from the end
        guard b.count >= 22, let end = stride(from: b.count - 22, through: max(0, b.count - 22 - 65535), by: -1).first(where: { b[$0...].starts(with: [0x50, 0x4b, 5, 6]) }) else { throw broken }
        let count = try number(end + 10, 2)
        var at = try number(end + 16, 4), files: [PluginFile] = [], total = 0
        for _ in 0..<count {
            guard try number(at, 4) == 0x02014b50 else { throw broken }
            let flags = try number(at + 8, 2), method = try number(at + 10, 2), check = try number(at + 16, 4)
            let packed = try number(at + 20, 4), size = try number(at + 24, 4)
            let nameLength = try number(at + 28, 2), mode = try number(at + 40, 2), kind = mode & 0xf000, start = try number(at + 42, 4)
            guard at + 46 + nameLength <= b.count, let name = String(bytes: b[(at + 46)..<(at + 46 + nameLength)], encoding: .utf8) else { throw broken }
            at += try 46 + nameLength + number(at + 30, 2) + number(at + 32, 2)

            guard flags & 1 == 0 else { throw PlainError("That .zip has a password.") }
            guard kind == 0 || kind == 0x8000 || kind == 0x4000 else { throw PlainError("“\(name)” is a link to another file, which isn't allowed.") }
            let isFolder = name.hasSuffix("/")
            let path = try SafePath.check(isFolder ? String(name.dropLast()) : name)
            if isFolder || path.contains("__MACOSX") || path.last == ".DS_Store" { continue }
            total += size
            try limits.check(files: files.count + 1, size: size, total: total, name: name)

            guard try number(start, 4) == 0x04034b50 else { throw broken }
            let from = try start + 30 + number(start + 26, 2) + number(start + 28, 2)
            guard from + packed <= b.count else { throw broken }
            let contents = try unpack(b[from..<(from + packed)], method: method, size: size) ?? { throw broken }()
            guard crc(contents) == UInt32(check) else { throw broken }
            files.append(PluginFile(path: path, data: Data(contents), isExecutable: mode & 0o111 != 0))
        }
        return files
    }

    private static func unpack(_ packed: ArraySlice<UInt8>, method: Int, size: Int) throws -> [UInt8]? {
        if method == 0 { return packed.count == size ? Array(packed) : nil }
        guard method == 8 else { throw PlainError("That .zip is packed in a way Softkey can't read.") }
        guard size > 0 else { return [] }
        var out = [UInt8](repeating: 0, count: size)        // never more than it said, which was checked
        let written = Array(packed).withUnsafeBufferPointer { compression_decode_buffer(&out, size, $0.baseAddress!, $0.count, nil, COMPRESSION_ZLIB) }
        return written == size ? out : nil
    }

    static func crc(_ bytes: [UInt8]) -> UInt32 {
        ~bytes.reduce(~UInt32(0)) { sum, byte in table[Int((sum ^ UInt32(byte)) & 0xff)] ^ (sum >> 8) }
    }
    private static let table: [UInt32] = (0..<256).map { (0..<8).reduce(UInt32($0)) { c, _ in c & 1 == 1 ? 0xedb88320 ^ (c >> 1) : c >> 1 } }
}
