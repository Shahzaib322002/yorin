import Foundation

/// The binary format sources and the host exchange values in: serde's
/// [postcard](https://postcard.jamesmunns.com/wire-format) wire format.
///
/// Unsigned integers are LEB128 varints, signed ones are zigzag-encoded first, floats are
/// little-endian IEEE 754, strings and sequences carry a varint length, `Option` is a `0`/`1`
/// tag, an enum is a varint variant index followed by its fields, and a struct is just its
/// fields in declaration order.
struct PostcardWriter {
    private(set) var bytes: [UInt8] = []

    mutating func varint(_ value: UInt64) {
        var value = value
        while value >= 0x80 {
            bytes.append(UInt8(value & 0x7F) | 0x80)
            value >>= 7
        }
        bytes.append(UInt8(value))
    }

    mutating func append(raw: [UInt8]) {
        bytes.append(contentsOf: raw)
    }

    mutating func int(_ value: Int64) {
        varint(UInt64(bitPattern: (value << 1) ^ (value >> 63)))
    }

    mutating func bool(_ value: Bool) {
        bytes.append(value ? 1 : 0)
    }

    mutating func f32(_ value: Float) {
        withUnsafeBytes(of: value.bitPattern.littleEndian) { bytes.append(contentsOf: $0) }
    }

    mutating func f64(_ value: Double) {
        withUnsafeBytes(of: value.bitPattern.littleEndian) { bytes.append(contentsOf: $0) }
    }

    mutating func string(_ value: String) {
        let utf8 = Array(value.utf8)
        varint(UInt64(utf8.count))
        bytes.append(contentsOf: utf8)
    }

    mutating func optional<T>(_ value: T?, _ write: (inout PostcardWriter, T) -> Void) {
        guard let value else {
            bytes.append(0)
            return
        }
        bytes.append(1)
        write(&self, value)
    }

    mutating func optionalString(_ value: String?) {
        optional(value) { $0.string($1) }
    }

    mutating func strings(_ values: [String]) {
        varint(UInt64(values.count))
        values.forEach { string($0) }
    }

    mutating func optionalStrings(_ values: [String]?) {
        optional(values) { $0.strings($1) }
    }

    /// A `HashMap<String, String>`, in key order so the output is stable.
    mutating func map(_ values: [String: String]) {
        varint(UInt64(values.count))
        for key in values.keys.sorted() {
            string(key)
            string(values[key] ?? "")
        }
    }
}

struct PostcardReader {
    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    private let bytes: [UInt8]
    private(set) var offset = 0

    init(_ bytes: [UInt8]) {
        self.bytes = bytes
    }

    var isAtEnd: Bool {
        offset >= bytes.count
    }

    mutating func byte() throws -> UInt8 {
        guard offset < bytes.count else { throw Failure(description: "Unexpected end of data") }
        defer { offset += 1 }
        return bytes[offset]
    }

    mutating func varint() throws -> UInt64 {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while true {
            let byte = try byte()
            guard shift < 64 else { throw Failure(description: "Varint too long") }
            result |= UInt64(byte & 0x7F) << shift
            if byte & 0x80 == 0 {
                return result
            }
            shift += 7
        }
    }

    mutating func int() throws -> Int64 {
        let raw = try varint()
        return Int64(bitPattern: raw >> 1) ^ -Int64(bitPattern: raw & 1)
    }

    mutating func int32() throws -> Int32 {
        try Int32(truncatingIfNeeded: int())
    }

    mutating func length() throws -> Int {
        let value = try varint()
        // Every element takes at least one byte, so a longer count means corrupt data.
        guard value <= UInt64(bytes.count - offset) else {
            throw Failure(description: "Implausible length \(value)")
        }
        return Int(value)
    }

    mutating func bool() throws -> Bool {
        switch try byte() {
        case 0: false
        case 1: true
        case let other: throw Failure(description: "Invalid bool \(other)")
        }
    }

    mutating func raw(_ count: Int) throws -> ArraySlice<UInt8> {
        guard count >= 0, offset + count <= bytes.count else {
            throw Failure(description: "Unexpected end of data")
        }
        defer { offset += count }
        return bytes[offset ..< offset + count]
    }

    mutating func f32() throws -> Float {
        let slice = try raw(4)
        let bits = slice.reversed().reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        return Float(bitPattern: bits)
    }

    mutating func f64() throws -> Double {
        let slice = try raw(8)
        let bits = slice.reversed().reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        return Double(bitPattern: bits)
    }

    mutating func string() throws -> String {
        let count = try length()
        let slice = try raw(count)
        guard let string = String(bytes: slice, encoding: .utf8) else {
            throw Failure(description: "Invalid UTF-8 string")
        }
        return string
    }

    mutating func optional<T>(_ read: (inout PostcardReader) throws -> T) throws -> T? {
        try bool() ? read(&self) : nil
    }

    mutating func optionalString() throws -> String? {
        try optional { try $0.string() }
    }

    mutating func optionalBool() throws -> Bool? {
        try optional { try $0.bool() }
    }

    mutating func array<T>(_ read: (inout PostcardReader) throws -> T) throws -> [T] {
        let count = try length()
        var values: [T] = []
        values.reserveCapacity(min(count, 1024))
        for _ in 0 ..< count {
            try values.append(read(&self))
        }
        return values
    }

    mutating func strings() throws -> [String] {
        try array { try $0.string() }
    }

    mutating func optionalStrings() throws -> [String]? {
        try optional { try $0.strings() }
    }

    mutating func map() throws -> [String: String] {
        let pairs = try array { reader in try (reader.string(), reader.string()) }
        return Dictionary(pairs, uniquingKeysWith: { _, last in last })
    }
}
