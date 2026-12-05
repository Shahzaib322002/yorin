import Foundation
import zlib

/// A read-only ZIP archive, enough for `.aix` packages, `PageContent::Zip` pages and SkyStream `.sky` files: stored
/// and deflated entries, found through the central directory. No ZIP64, encryption or spanning.
public struct ZipArchive: Sendable {
    public struct Entry: Sendable {
        public let path: String
        public let method: UInt16
        public let compressedSize: Int
        public let uncompressedSize: Int
        public let localHeaderOffset: Int
    }

    public enum Failure: Error, LocalizedError {
        case notAZip
        case unsupported(String)
        case corrupt(String)
        /// The entry is larger than the caller's limit.
        case tooLarge

        public var errorDescription: String? {
            switch self {
            case .notAZip: "The file is not a ZIP archive."
            case let .unsupported(detail): "Unsupported ZIP archive: \(detail)"
            case let .corrupt(detail): "Damaged ZIP archive: \(detail)"
            case .tooLarge: "The ZIP entry is too large."
            }
        }
    }

    public let data: Data
    public let entries: [String: Entry]

    public init(data: Data) throws {
        self.data = data
        entries = try Self.readCentralDirectory(data)
    }

    /// The uncompressed contents of `path`, or nil when the archive has no such file. With `limit`, an entry that
    /// says or turns out to be larger fails with `.tooLarge` (inflating stops there).
    public func contents(of path: String, limit: Int? = nil) throws -> Data? {
        guard let entry = entries[path] else { return nil }
        if let limit, entry.uncompressedSize > limit {
            throw Failure.tooLarge
        }
        let header = entry.localHeaderOffset
        guard try Self.uint32(data, header) == 0x0403_4B50 else { throw Failure.corrupt("bad local header") }
        let nameLength = try Int(Self.uint16(data, header + 26))
        let extraLength = try Int(Self.uint16(data, header + 28))
        let start = header + 30 + nameLength + extraLength
        guard start + entry.compressedSize <= data.count else { throw Failure.corrupt("truncated entry") }
        let compressed = data.subdata(in: data.startIndex + start ..< data.startIndex + start + entry.compressedSize)
        switch entry.method {
        case 0:
            if let limit, compressed.count > limit {
                throw Failure.tooLarge
            }
            return compressed
        case 8: return try Self.inflate(compressed, expectedSize: entry.uncompressedSize, limit: limit)
        default: throw Failure.unsupported("compression method \(entry.method)")
        }
    }

    // MARK: Parsing

    private static func readCentralDirectory(_ data: Data) throws -> [String: Entry] {
        let end = try endOfCentralDirectory(data)
        let count = try Int(uint16(data, end + 10))
        var offset = try Int(uint32(data, end + 16))
        var entries: [String: Entry] = [:]
        for _ in 0 ..< count {
            guard try uint32(data, offset) == 0x0201_4B50 else { throw Failure.corrupt("bad directory entry") }
            let nameLength = try Int(uint16(data, offset + 28))
            let extraLength = try Int(uint16(data, offset + 30))
            let commentLength = try Int(uint16(data, offset + 32))
            guard offset + 46 + nameLength <= data.count else { throw Failure.corrupt("truncated name") }
            let nameStart = data.startIndex + offset + 46
            let path = String(bytes: data[nameStart ..< nameStart + nameLength], encoding: .utf8) ?? ""
            entries[path] = try Entry(
                path: path,
                method: uint16(data, offset + 10),
                compressedSize: Int(uint32(data, offset + 20)),
                uncompressedSize: Int(uint32(data, offset + 24)),
                localHeaderOffset: Int(uint32(data, offset + 42))
            )
            offset += 46 + nameLength + extraLength + commentLength
        }
        return entries
    }

    /// The end-of-central-directory record, searched backwards past any archive comment.
    private static func endOfCentralDirectory(_ data: Data) throws -> Int {
        guard data.count >= 22 else { throw Failure.notAZip }
        let lowest = max(0, data.count - 22 - 0xFFFF)
        var offset = data.count - 22
        while offset >= lowest {
            if try uint32(data, offset) == 0x0605_4B50 {
                return offset
            }
            offset -= 1
        }
        throw Failure.notAZip
    }

    private static func uint16(_ data: Data, _ offset: Int) throws -> UInt16 {
        guard offset >= 0, offset + 2 <= data.count else { throw Failure.corrupt("offset out of range") }
        let base = data.startIndex + offset
        return UInt16(data[base]) | UInt16(data[base + 1]) << 8
    }

    private static func uint32(_ data: Data, _ offset: Int) throws -> UInt32 {
        guard offset >= 0, offset + 4 <= data.count else { throw Failure.corrupt("offset out of range") }
        let base = data.startIndex + offset
        return (0 ..< 4).reduce(UInt32(0)) { $0 | UInt32(data[base + $1]) << (8 * $1) }
    }

    /// Raw DEFLATE (no zlib header), as ZIP stores it.
    private static func inflate(_ compressed: Data, expectedSize: Int, limit: Int?) throws -> Data {
        var stream = z_stream()
        guard inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw Failure.corrupt("inflate init")
        }
        defer { inflateEnd(&stream) }
        var output = Data(capacity: min(expectedSize, limit ?? expectedSize))
        var input = compressed
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        var status: Int32 = Z_OK
        try input.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
            stream.next_in = raw.bindMemory(to: Bytef.self).baseAddress
            stream.avail_in = uInt(raw.count)
            repeat {
                let produced = try buffer.withUnsafeMutableBufferPointer { out in
                    stream.next_out = out.baseAddress
                    stream.avail_out = uInt(out.count)
                    status = zlib.inflate(&stream, Z_NO_FLUSH)
                    guard status == Z_OK || status == Z_STREAM_END else { throw Failure.corrupt("inflate \(status)") }
                    return out.count - Int(stream.avail_out)
                }
                output.append(contentsOf: buffer[0 ..< produced])
                if let limit, output.count > limit {
                    throw Failure.tooLarge
                }
                if status == Z_OK, produced == 0, stream.avail_in == 0 {
                    throw Failure.corrupt("truncated deflate stream")
                }
            } while status != Z_STREAM_END
        }
        return output
    }
}
