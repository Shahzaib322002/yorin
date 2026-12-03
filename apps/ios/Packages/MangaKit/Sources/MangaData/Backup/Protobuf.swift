import Foundation

/// Just enough protobuf for Tachiyomi backups (kotlinx.serialization's ProtoBuf format):
/// varints, fixed32 floats, length-delimited strings and messages, repeated fields packed or not.
/// Unknown fields are skipped, so backups from J2K, Mihon and other forks all read.
enum Protobuf {
    enum WireType: UInt64 {
        case varint = 0
        case fixed64 = 1
        case lengthDelimited = 2
        case fixed32 = 5
    }

    struct DecodingError: Error, Equatable {
        let reason: String
    }

    /// One field as read from the wire.
    enum Value {
        case varint(UInt64)
        case fixed64(UInt64)
        case fixed32(UInt32)
        case bytes(Data)

        var uint64: UInt64 {
            switch self {
            case let .varint(value), let .fixed64(value): value
            case let .fixed32(value): UInt64(value)
            case .bytes: 0
            }
        }

        var int: Int {
            Int(truncatingIfNeeded: Int64(bitPattern: uint64))
        }

        var int64: Int64 {
            Int64(bitPattern: uint64)
        }

        var bool: Bool {
            uint64 != 0
        }

        var float: Float {
            if case let .fixed32(bits) = self {
                return Float(bitPattern: bits)
            }
            return 0
        }

        var double: Double {
            switch self {
            case let .fixed64(bits): Double(bitPattern: bits)
            case let .fixed32(bits): Double(Float(bitPattern: bits))
            default: 0
            }
        }

        /// A zigzag-encoded (`sint64`) varint.
        var sint64: Int64 {
            let raw = uint64
            return Int64(bitPattern: raw >> 1) ^ -Int64(bitPattern: raw & 1)
        }

        var data: Data {
            if case let .bytes(data) = self {
                return data
            }
            return Data()
        }

        var string: String {
            String(bytes: data, encoding: .utf8) ?? ""
        }

        /// A repeated varint field may arrive packed (one length-delimited run) or one per tag.
        var packedVarints: [UInt64] {
            switch self {
            case let .bytes(data):
                var reader = Reader(data)
                var values: [UInt64] = []
                while !reader.isAtEnd, let value = try? reader.readVarint() {
                    values.append(value)
                }
                return values
            default:
                return [uint64]
            }
        }
    }

    struct Reader {
        private let bytes: [UInt8]
        private var position = 0

        init(_ data: Data) {
            bytes = [UInt8](data)
        }

        var isAtEnd: Bool {
            position >= bytes.count
        }

        mutating func readVarint() throws -> UInt64 {
            var result: UInt64 = 0
            var shift: UInt64 = 0
            while position < bytes.count {
                let byte = bytes[position]
                position += 1
                result |= UInt64(byte & 0x7F) << shift
                if byte & 0x80 == 0 {
                    return result
                }
                shift += 7
                guard shift < 64 else { throw DecodingError(reason: "varint too long") }
            }
            throw DecodingError(reason: "truncated varint")
        }

        private mutating func read(count: Int) throws -> [UInt8] {
            guard count >= 0, position + count <= bytes.count else { throw DecodingError(reason: "truncated field") }
            defer { position += count }
            return Array(bytes[position ..< position + count])
        }

        /// The next (field number, value), or nil at the end.
        mutating func next() throws -> (Int, Value)? {
            guard !isAtEnd else { return nil }
            let key = try readVarint()
            let field = Int(key >> 3)
            switch WireType(rawValue: key & 7) {
            case .varint: return try (field, .varint(readVarint()))
            case .fixed64:
                let raw = try read(count: 8)
                return (
                    field,
                    .fixed64(raw.enumerated().reduce(0) { $0 | UInt64($1.element) << (8 * UInt64($1.offset)) })
                )
            case .fixed32:
                let raw = try read(count: 4)
                return (
                    field,
                    .fixed32(raw.enumerated().reduce(0) { $0 | UInt32($1.element) << (8 * UInt32($1.offset)) })
                )
            case .lengthDelimited:
                let length = try Int(readVarint())
                return try (field, .bytes(Data(read(count: length))))
            case nil:
                throw DecodingError(reason: "unsupported wire type \(key & 7)")
            }
        }

        /// Every field, in order (repeated fields appear several times).
        mutating func fields() throws -> [(Int, Value)] {
            var fields: [(Int, Value)] = []
            while let field = try next() {
                fields.append(field)
            }
            return fields
        }
    }

    struct Writer {
        private(set) var data = Data()

        private mutating func varint(_ value: UInt64) {
            var value = value
            while value >= 0x80 {
                data.append(UInt8(value & 0x7F) | 0x80)
                value >>= 7
            }
            data.append(UInt8(value))
        }

        private mutating func key(_ field: Int, _ type: WireType) {
            varint(UInt64(field) << 3 | type.rawValue)
        }

        mutating func int(_ field: Int, _ value: Int64, always: Bool = false) {
            guard always || value != 0 else { return }
            key(field, .varint)
            varint(UInt64(bitPattern: value))
        }

        mutating func int(_ field: Int, _ value: Int, always: Bool = false) {
            int(field, Int64(value), always: always)
        }

        mutating func bool(_ field: Int, _ value: Bool, always: Bool = false) {
            guard always || value else { return }
            key(field, .varint)
            varint(value ? 1 : 0)
        }

        mutating func float(_ field: Int, _ value: Float) {
            guard value != 0 else { return }
            key(field, .fixed32)
            let bits = value.bitPattern
            for shift in stride(from: 0, to: 32, by: 8) {
                data.append(UInt8((bits >> UInt32(shift)) & 0xFF))
            }
        }

        /// A double as fixed64, as kotlinx writes `Double`.
        mutating func double(_ field: Int, _ value: Double, always: Bool = false) {
            guard always || value != 0 else { return }
            key(field, .fixed64)
            let bits = value.bitPattern
            for shift in stride(from: 0, to: 64, by: 8) {
                data.append(UInt8((bits >> UInt64(shift)) & 0xFF))
            }
        }

        /// A zigzag varint (`sint64`).
        mutating func sint64(_ field: Int, _ value: Int64, always: Bool = false) {
            guard always || value != 0 else { return }
            key(field, .varint)
            varint(UInt64(bitPattern: (value << 1) ^ (value >> 63)))
        }

        mutating func string(_ field: Int, _ value: String?, always: Bool = false) {
            guard let value, always || !value.isEmpty else { return }
            bytes(field, Data(value.utf8))
        }

        mutating func bytes(_ field: Int, _ value: Data) {
            key(field, .lengthDelimited)
            varint(UInt64(value.count))
            data.append(value)
        }

        mutating func message(_ field: Int, _ build: (inout Writer) -> Void) {
            var nested = Writer()
            build(&nested)
            bytes(field, nested.data)
        }
    }
}
