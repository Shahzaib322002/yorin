import Foundation
import Testing
@testable import Tachiyomi

/// The WebAssembly converter is offered to the engine only when the runtime has `wasm/converter.wasm`.
struct WasmConverterTests {
    @Test func theConverterNeedsTheRuntimesWasmFolder() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("wasm-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let wasm = root.appendingPathComponent("wasm", isDirectory: true)
        #expect(WasmConverter.folder(in: wasm) == nil)
        try FileManager.default.createDirectory(at: wasm, withIntermediateDirectories: true)
        #expect(WasmConverter.folder(in: wasm) == nil)
        try Data([0]).write(to: wasm.appendingPathComponent("converter.wasm"))
        #expect(WasmConverter.folder(in: wasm) == wasm)
    }
}
