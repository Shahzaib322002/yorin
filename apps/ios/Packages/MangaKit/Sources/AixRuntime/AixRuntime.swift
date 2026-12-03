import Foundation
import os
import WasmKit

/// Runs one source's WebAssembly on a serial queue of its own.
///
/// WebAssembly calls are synchronous and block while a request is in flight, so they never run
/// on Swift concurrency's threads. The instance is created on first use (running the module's
/// `start`), and thrown away after a panic or trap so the next call starts clean.
final class AixRuntime: @unchecked Sendable {
    // Everything mutable is only touched on `queue`.
    private let queue: DispatchQueue
    private let wasm: [UInt8]
    private let services: AixHostServices
    private var module: Module?
    private var instance: AixInstance?

    init(label: String, wasm: [UInt8], services: AixHostServices) {
        queue = DispatchQueue(label: "aidoku.\(label)", qos: .userInitiated)
        self.wasm = wasm
        self.services = services
    }

    /// Runs `body` against a ready instance, on the source's queue.
    func run<T: Sendable>(_ body: @escaping @Sendable (AixInstance) throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                do {
                    let instance = try ready()
                    let value = try body(instance)
                    if instance.aborted {
                        self.instance = nil
                    }
                    continuation.resume(returning: value)
                } catch {
                    if instance?.aborted ?? true {
                        instance = nil
                    }
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func ready() throws -> AixInstance {
        if let instance {
            return instance
        }
        let module = try module ?? parseWasm(bytes: wasm)
        self.module = module
        let created = try AixInstance(module: module, host: services)
        try created.callVoid("start")
        instance = created
        return created
    }

    /// The names of the module's exported functions, without instantiating it.
    static func exports(of wasm: [UInt8]) throws -> Set<String> {
        let module = try parseWasm(bytes: wasm)
        return Set(module.exports.compactMap { export in
            if case .function = export.descriptor {
                return export.name
            }
            return nil
        })
    }
}

// MARK: - Calls

extension AixInstance {
    /// Hands `bytes` to the source as an input descriptor for the duration of `body`.
    private func withInput<T>(_ bytes: [UInt8], _ body: (Int32) throws -> T) rethrows -> T {
        let rid = descriptors.add(bytes: bytes)
        defer { descriptors.remove(rid) }
        return try body(rid)
    }

    private func decode<T>(_ bytes: [UInt8], _ read: (inout PostcardReader) throws -> T) throws -> T {
        var reader = PostcardReader(bytes)
        do {
            return try read(&reader)
        } catch {
            throw AixError.invalidResult(String(describing: error))
        }
    }

    func searchMangaList(query: String?, page: Int, filters: [AixFilterValue]) throws -> AixMangaPage {
        let encodedFilters = PostcardWriter.encode { writer in
            writer.varint(UInt64(filters.count))
            filters.forEach { $0.encode(to: &writer) }
        }
        let bytes = try withInput(Array((query ?? "").utf8)) { queryRid in
            try withInput(encodedFilters) { filtersRid in
                try callResult("get_search_manga_list", [
                    .i32(UInt32(bitPattern: queryRid)),
                    .i32(UInt32(page)),
                    .i32(UInt32(bitPattern: filtersRid)),
                ])
            }
        }
        return try decode(bytes) { try AixMangaPage(from: &$0) }
    }

    func mangaList(listing: AixListing, page: Int) throws -> AixMangaPage {
        let bytes = try withInput(PostcardWriter.encode { listing.encode(to: &$0) }) { rid in
            try callResult("get_manga_list", [.i32(UInt32(bitPattern: rid)), .i32(UInt32(page))])
        }
        return try decode(bytes) { try AixMangaPage(from: &$0) }
    }

    func mangaUpdate(_ manga: AixManga, details: Bool, chapters: Bool) throws -> AixManga {
        let bytes = try withInput(PostcardWriter.encode { manga.encode(to: &$0) }) { rid in
            try callResult("get_manga_update", [
                .i32(UInt32(bitPattern: rid)),
                .i32(details ? 1 : 0),
                .i32(chapters ? 1 : 0),
            ])
        }
        return try decode(bytes) { try AixManga(from: &$0) }
    }

    func pageList(manga: AixManga, chapter: AixChapter) throws -> [AixPage] {
        let bytes = try withInput(PostcardWriter.encode { manga.encode(to: &$0) }) { mangaRid in
            try withInput(PostcardWriter.encode { chapter.encode(to: &$0) }) { chapterRid in
                try callResult("get_page_list", [
                    .i32(UInt32(bitPattern: mangaRid)),
                    .i32(UInt32(bitPattern: chapterRid)),
                ])
            }
        }
        return try decode(bytes) { try $0.array { try AixPage(from: &$0) } }
    }

    func listings() throws -> [AixListing] {
        let bytes = try callResult("get_listings", [])
        return try decode(bytes) { try $0.array { try AixListing(from: &$0) } }
    }

    func dynamicFilters() throws -> [AixFilter] {
        let bytes = try callResult("get_filters", [])
        return try decode(bytes) { try $0.array { try AixFilter(from: &$0) } }
    }

    func dynamicSettings() throws -> [AixSetting] {
        let bytes = try callResult("get_settings", [])
        return try decode(bytes) { try $0.array { try AixSetting.read(from: &$0) }.flatMap(\.self) }
    }

    func baseURL() throws -> String {
        try decode(callResult("get_base_url", [])) { try $0.string() }
    }

    /// The request the source wants an image fetched with (`get_image_request`).
    func imageRequest(url: String, context: [String: String]?) throws -> URLRequest {
        let bytes = try withInput(PostcardWriter.encode { $0.string(url) }) { urlRid in
            try withOptionalContext(context) { contextRid in
                try callResult("get_image_request", [
                    .i32(UInt32(bitPattern: urlRid)),
                    .i32(UInt32(bitPattern: contextRid)),
                ])
            }
        }
        let rid = try decode(bytes) { try $0.int32() }
        defer { descriptors.remove(rid) }
        guard let request = descriptors.get(rid, as: NetRequest.self)?.urlRequest else {
            throw AixError.invalidResult("get_image_request returned no request")
        }
        return request
    }

    /// Runs `process_page_image` on a downloaded image and returns the image to show.
    func processPageImage(_ data: Data, response: AixImageResponseInfo, context: [String: String]?) throws -> Data {
        let imageRid = descriptors.add(HostImage(data: data))
        defer { descriptors.remove(imageRid) }
        let encoded = PostcardWriter.encode { writer in
            AixImageResponse(
                code: response.code,
                headers: response.headers,
                requestURL: response.url,
                requestHeaders: response.requestHeaders,
                image: imageRid
            ).encode(to: &writer)
        }
        let bytes = try withInput(encoded) { responseRid in
            try withOptionalContext(context) { contextRid in
                try callResult("process_page_image", [
                    .i32(UInt32(bitPattern: responseRid)),
                    .i32(UInt32(bitPattern: contextRid)),
                ])
            }
        }
        let resultRid = try decode(bytes) { try $0.int32() }
        defer { descriptors.remove(resultRid) }
        guard let output = descriptors.get(resultRid, as: HostImage.self)?.encoded else {
            throw AixError.invalidResult("process_page_image returned no image")
        }
        return output
    }

    /// The encoded image behind a `PageContent::Image` descriptor, which is then released.
    func takeImage(_ rid: Int32) -> Data? {
        defer { descriptors.remove(rid) }
        return descriptors.get(rid, as: HostImage.self)?.encoded
    }

    private func withOptionalContext<T>(_ context: [String: String]?, _ body: (Int32) throws -> T) rethrows -> T {
        guard let context else { return try body(-1) }
        return try withInput(PostcardWriter.encode { $0.map(context) }, body)
    }
}

/// What `process_page_image` is told about the image's response.
struct AixImageResponseInfo: Sendable {
    let code: Int
    let headers: [String: String]
    let url: String?
    let requestHeaders: [String: String]
}
