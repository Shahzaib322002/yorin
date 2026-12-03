import Foundation
import WasmKit

/// The host functions sources import, by `"module.name"`. Signatures and result codes follow the
/// `extern "C"` declarations in aidoku-rs (`crates/lib/src/imports`), which are the ABI.
///
/// Descriptors are positive; negative results are each module's error codes.
enum AixImports {
    typealias Handler = @Sendable (AixInstance, [Value]) throws -> [Value]

    static let handlers: [String: Handler] = {
        var all: [String: Handler] = [:]
        for (module, table) in [
            ("env", env), ("std", std), ("defaults", defaults), ("net", net), ("html", html),
            ("js", js), ("canvas", canvas),
        ] {
            for (name, handler) in table {
                all["\(module).\(name)"] = handler
            }
        }
        return all
    }()

    /// A stand-in for an import this host does not know, so the module still loads. It returns
    /// -1 (an error in every module) or zero, and logs the call.
    static func missing(
        _ module: String,
        _ name: String,
        type: FunctionType,
        log: @escaping @Sendable (String) -> Void
    ) -> Handler {
        { _, _ in
            log("Unsupported host function \(module).\(name)")
            return type.results.map { kind -> Value in
                switch kind {
                case .i32: .i32(UInt32(bitPattern: -1))
                case .i64: .i64(UInt64(bitPattern: -1))
                case .f32: .f32(Float(-1).bitPattern)
                case .f64: .f64(Double(-1).bitPattern)
                default: .i32(0)
                }
            }
        }
    }

    static func result(_ value: Int32) -> [Value] {
        [.i32(UInt32(bitPattern: value))]
    }

    static func result(_ value: Bool) -> [Value] {
        [.i32(value ? 1 : 0)]
    }

    // MARK: env

    static let env: [String: Handler] = [
        "print": { instance, args in
            let message = try instance.readString(args.u32(0), count: args.int(1))
            instance.lastPrint = message
            instance.host.log(message)
            return []
        },
        "abort": { instance, _ in
            instance.aborted = true
            throw AixError.aborted(instance.lastPrint ?? "abort")
        },
        "sleep": { _, args in
            let seconds = min(max(args.i32(0), 0), 30)
            Thread.sleep(forTimeInterval: TimeInterval(seconds))
            return []
        },
        // Partial results let Aidoku show a listing before it finishes; the final result is the
        // same data, so they are ignored here.
        "send_partial_result": { _, _ in [] },
    ]

    // MARK: std

    static let std: [String: Handler] = [
        "destroy": { instance, args in
            instance.descriptors.remove(args.i32(0))
            return []
        },
        "buffer_len": { instance, args in
            guard let buffer = instance.descriptors.get(args.i32(0), as: ByteBuffer.self) else { return result(-1) }
            return result(Int32(buffer.bytes.count))
        },
        "read_buffer": { instance, args in
            guard let buffer = instance.descriptors.get(args.i32(0), as: ByteBuffer.self) else { return result(-1) }
            let size = args.int(2)
            guard size <= buffer.bytes.count else { return result(-2) }
            try instance.write(Array(buffer.bytes.prefix(size)), at: args.u32(1))
            return result(0)
        },
        "current_date": { _, _ in [.f64(Date().timeIntervalSince1970.rounded(.down).bitPattern)] },
        "utc_offset": { _, _ in [.i64(UInt64(bitPattern: Int64(-TimeZone.current.secondsFromGMT())))] },
        "parse_date": { instance, args in
            let string = try instance.readString(args.u32(0), count: args.int(1))
            let format = try instance.readString(args.u32(2), count: args.int(3))
            let locale = try instance.readString(args.u32(4), count: args.int(5))
            let timezone = try instance.readString(args.u32(6), count: args.int(7))
            let date = DateParsing.parse(string, format: format, locale: locale, timezone: timezone)
            return [.f64((date?.timeIntervalSince1970 ?? -5).bitPattern)]
        },
    ]

    // MARK: defaults

    static let defaults: [String: Handler] = [
        "get": { instance, args in
            let key = try instance.readString(args.u32(0), count: args.int(1))
            guard let value = instance.host.defaults.get(key) else { return result(-2) }
            return result(instance.descriptors.add(bytes: value.encoded))
        },
        "set": { instance, args in
            let key = try instance.readString(args.u32(0), count: args.int(1))
            guard let kind = AixDefaults.Kind(rawValue: UInt8(truncatingIfNeeded: args.u32(2))) else {
                return result(-2)
            }
            if kind == .null {
                instance.host.defaults.set(key, nil)
                return result(0)
            }
            let bytes = try instance.readResultBytes(at: args.u32(3))
            guard let value = AixDefaults.Value(kind: kind, encoded: bytes) else { return result(-4) }
            instance.host.defaults.set(key, value)
            return result(0)
        },
    ]
}

// MARK: - Arguments

extension [Value] {
    func u32(_ index: Int) -> UInt32 {
        guard indices.contains(index) else { return 0 }
        switch self[index] {
        case let .i32(value): return value
        case let .i64(value): return UInt32(truncatingIfNeeded: value)
        default: return 0
        }
    }

    func i32(_ index: Int) -> Int32 {
        Int32(bitPattern: u32(index))
    }

    /// A length or size argument (`usize` in the bindings).
    func int(_ index: Int) -> Int {
        Int(u32(index))
    }

    func f32(_ index: Int) -> Float {
        guard indices.contains(index), case let .f32(bits) = self[index] else { return 0 }
        return Float(bitPattern: bits)
    }

    func f64(_ index: Int) -> Double {
        guard indices.contains(index), case let .f64(bits) = self[index] else { return 0 }
        return Double(bitPattern: bits)
    }
}

// MARK: - Dates

/// `std.parse_date`: a date in a `DateFormatter` format, as the bindings document.
enum DateParsing {
    /// NSCache is thread-safe, and DateFormatter's parsing is too.
    private nonisolated(unsafe) static let cache = NSCache<NSString, DateFormatter>()

    static func parse(_ string: String, format: String, locale: String, timezone: String) -> Date? {
        let key = "\(format)|\(locale)|\(timezone)" as NSString
        let formatter: DateFormatter
        if let cached = cache.object(forKey: key) {
            formatter = cached
        } else {
            formatter = DateFormatter()
            formatter.dateFormat = format
            formatter.locale = Locale(identifier: locale.isEmpty ? "en_US_POSIX" : locale)
            formatter.timeZone = switch timezone {
            case "", "UTC": TimeZone(identifier: "UTC")
            case "current": .current
            default: TimeZone(identifier: timezone) ?? TimeZone(identifier: "UTC")
            }
            cache.setObject(formatter, forKey: key)
        }
        return formatter.date(from: string.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
