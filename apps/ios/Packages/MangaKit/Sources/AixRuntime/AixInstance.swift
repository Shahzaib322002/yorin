import Foundation
import os
import WasmKit

/// Errors from running a source's WebAssembly.
public enum AixError: Error, LocalizedError, Equatable {
    /// The source returned an error message.
    case message(String)
    /// The source returned one of aidoku-rs's error codes.
    case code(Int32, function: String)
    /// The source panicked or trapped.
    case aborted(String)
    /// The module needs something this host cannot give it.
    case unsupported(String)
    case invalidResult(String)

    public var errorDescription: String? {
        switch self {
        case let .message(text): text
        case let .code(code, function): "The source failed in \(function) (\(Self.describe(code)))."
        case let .aborted(detail): "The source crashed: \(detail)"
        case let .unsupported(detail): "Not supported for Aidoku sources: \(detail)"
        case let .invalidResult(detail): "The source returned something unreadable: \(detail)"
        }
    }

    /// `AidokuError::error_code`.
    private static func describe(_ code: Int32) -> String {
        switch code {
        case -1: "invalid input"
        case -2: "not implemented"
        case -3: "network error"
        case -4: "HTML error"
        case -5: "JavaScript error"
        case -6: "image error"
        case -7: "text encoding error"
        case -8: "JSON error"
        case -9: "unreadable input"
        default: "code \(code)"
        }
    }
}

/// A source's WebAssembly instance and everything its imports hand out (descriptors).
///
/// Not thread-safe: an `AixRuntime` only touches it on its own serial queue. Host functions run
/// synchronously inside a WebAssembly call, on that queue.
final class AixInstance {
    let engine: Engine
    let store: Store
    private(set) var instance: Instance!
    private(set) var memory: Memory!
    var descriptors = DescriptorStore()
    let host: AixHostServices
    /// The last error a host function swallowed into an error code (a network failure, a
    /// Cloudflare check), so it can explain a failed call better than the code can.
    var lastHostError: Error?
    /// The last line the source printed: a panic prints its message just before `abort`.
    var lastPrint: String?
    /// `env.abort` was called: the call is unwinding and the instance must not be reused.
    var aborted = false

    init(module: Module, host: AixHostServices) throws {
        engine = Engine()
        store = Store(engine: engine)
        self.host = host
        var imports = Imports()
        let handlers = AixImports.handlers
        for entry in module.imports {
            guard case let .function(typeIndex) = entry.descriptor else { continue }
            let type = module.types[Int(typeIndex)]
            let handler = handlers["\(entry.module).\(entry.name)"]
                ?? AixImports.missing(entry.module, entry.name, type: type, log: host.log)
            imports.define(
                module: entry.module,
                name: entry.name,
                Function(store: store, type: type) { [weak self] _, args in
                    guard let self else { throw AixError.aborted("instance released") }
                    return try handler(self, args)
                }
            )
        }
        instance = try module.instantiate(store: store, imports: imports)
        guard let memory = instance.exports[memory: "memory"] else {
            throw AixError.unsupported("the module exports no memory")
        }
        self.memory = memory
    }

    func hasExport(_ name: String) -> Bool {
        instance.exports[function: name] != nil
    }

    /// Calls an export that returns nothing useful (`start`).
    func callVoid(_ name: String, _ args: [Value] = []) throws {
        guard let function = instance.exports[function: name] else { return }
        _ = try invoke(function, name, args)
    }

    /// Calls an export that returns a result pointer and returns the postcard bytes it points at.
    func callResult(_ name: String, _ args: [Value]) throws -> [UInt8] {
        guard let function = instance.exports[function: name] else {
            throw AixError.unsupported("the source has no \(name)")
        }
        lastHostError = nil
        let results = try invoke(function, name, args)
        guard case let .i32(raw)? = results.first else { throw AixError.invalidResult("\(name) returned nothing") }
        let pointer = Int32(bitPattern: raw)
        if pointer < 0 {
            throw lastHostError ?? AixError.code(pointer, function: name)
        }
        defer { try? callVoid("free_result", [.i32(raw)]) }
        let length = try readInt32(at: UInt32(raw))
        if length == -1 {
            let total = try readInt32(at: UInt32(raw) + 8)
            let message = try read(UInt32(raw) + 12, count: max(0, Int(total) - 12))
            throw AixError.message(String(bytes: message, encoding: .utf8) ?? "Unknown error")
        }
        guard length >= 8 else { throw AixError.invalidResult("\(name) returned length \(length)") }
        return try read(UInt32(raw) + 8, count: Int(length) - 8)
    }

    private func invoke(_ function: Function, _ name: String, _ args: [Value]) throws -> [Value] {
        do {
            return try function(args)
        } catch let error as AixError {
            aborted = true
            throw error
        } catch {
            aborted = true
            throw lastHostError ?? AixError.aborted("\(name): \(error)")
        }
    }

    // MARK: Guest memory

    private var memorySize: Int {
        memory.data.count
    }

    func read(_ pointer: UInt32, count: Int) throws -> [UInt8] {
        guard count > 0 else { return [] }
        try checkBounds(pointer, count)
        return memory.withUnsafeMutableBufferPointer(offset: UInt(pointer), count: count) { Array($0) }
    }

    func readString(_ pointer: UInt32, count: Int) throws -> String {
        // Invalid UTF-8 is replaced rather than refused, as Rust strings never contain any.
        try String(bytes: read(pointer, count: count), encoding: .utf8) ?? ""
    }

    func readInt32(at pointer: UInt32) throws -> Int32 {
        let bytes = try read(pointer, count: 4)
        return Int32(bitPattern: bytes.reversed().reduce(UInt32(0)) { ($0 << 8) | UInt32($1) })
    }

    func write(_ bytes: [UInt8], at pointer: UInt32) throws {
        guard !bytes.isEmpty else { return }
        try checkBounds(pointer, bytes.count)
        memory.withUnsafeMutableBufferPointer(offset: UInt(pointer), count: bytes.count) { buffer in
            buffer.copyBytes(from: bytes)
        }
    }

    private func checkBounds(_ pointer: UInt32, _ count: Int) throws {
        guard Int(pointer) + count <= memorySize else {
            throw AixError.aborted("memory access out of bounds")
        }
    }

    /// Bytes a source passed as a result pointer (`[len][cap][postcard…]`), as `defaults.set` and
    /// `canvas.stroke` receive.
    func readResultBytes(at pointer: UInt32) throws -> [UInt8] {
        let length = try readInt32(at: pointer)
        guard length >= 8 else { return [] }
        return try read(pointer + 8, count: Int(length) - 8)
    }
}

/// What host functions need from the app: HTTP, settings, logging.
struct AixHostServices {
    let network: AixNetwork
    let defaults: AixDefaults
    let log: @Sendable (String) -> Void
}

/// Objects handed to the source by reference, as positive integer descriptors.
struct DescriptorStore {
    private var next: Int32 = 1
    private var objects: [Int32: AnyObject] = [:]

    mutating func add(_ object: AnyObject) -> Int32 {
        let rid = next
        objects[rid] = object
        next = next == Int32.max ? 1 : next + 1
        return rid
    }

    /// Stores raw bytes (a string or postcard value) for `buffer_len` and `read_buffer`.
    mutating func add(bytes: [UInt8]) -> Int32 {
        add(ByteBuffer(bytes))
    }

    mutating func add(string: String) -> Int32 {
        add(bytes: Array(string.utf8))
    }

    subscript(rid: Int32) -> AnyObject? {
        objects[rid]
    }

    func get<T: AnyObject>(_ rid: Int32, as _: T.Type = T.self) -> T? {
        objects[rid] as? T
    }

    mutating func remove(_ rid: Int32) {
        objects[rid] = nil
    }
}

/// Bytes behind a descriptor.
final class ByteBuffer {
    let bytes: [UInt8]

    init(_ bytes: [UInt8]) {
        self.bytes = bytes
    }
}
