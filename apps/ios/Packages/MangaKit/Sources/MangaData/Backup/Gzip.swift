import Foundation
import zlib

/// Gzip for `.tachibk` files, on the system zlib.
package enum Gzip {
    struct Failure: Error {
        let code: Int32
    }

    package static func isGzip(_ data: Data) -> Bool {
        data.count > 2 && data[data.startIndex] == 0x1F && data[data.startIndex + 1] == 0x8B
    }

    package static func decompress(_ data: Data) throws -> Data {
        var stream = z_stream()
        // 15 + 32: accept a gzip or zlib header.
        guard inflateInit2_(&stream, 15 + 32, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw Failure(code: -1)
        }
        defer { inflateEnd(&stream) }
        var output = Data()
        var input = data
        let chunk = 64 * 1024
        var buffer = [UInt8](repeating: 0, count: chunk)
        var status: Int32 = Z_OK
        try input.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
            stream.next_in = raw.bindMemory(to: Bytef.self).baseAddress
            stream.avail_in = uInt(raw.count)
            repeat {
                try buffer.withUnsafeMutableBufferPointer { out in
                    stream.next_out = out.baseAddress
                    stream.avail_out = uInt(chunk)
                    status = inflate(&stream, Z_NO_FLUSH)
                    guard status == Z_OK || status == Z_STREAM_END else { throw Failure(code: status) }
                    output.append(out.baseAddress!, count: chunk - Int(stream.avail_out))
                }
            } while status != Z_STREAM_END
        }
        return output
    }

    package static func compress(_ data: Data) throws -> Data {
        var stream = z_stream()
        // 15 + 16: write a gzip header.
        guard deflateInit2_(
            &stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, 15 + 16, 8, Z_DEFAULT_STRATEGY,
            ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)
        ) == Z_OK else {
            throw Failure(code: -1)
        }
        defer { deflateEnd(&stream) }
        var output = Data()
        var input = data
        let chunk = 64 * 1024
        var buffer = [UInt8](repeating: 0, count: chunk)
        var status: Int32 = Z_OK
        try input.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
            stream.next_in = raw.bindMemory(to: Bytef.self).baseAddress
            stream.avail_in = uInt(raw.count)
            repeat {
                try buffer.withUnsafeMutableBufferPointer { out in
                    stream.next_out = out.baseAddress
                    stream.avail_out = uInt(chunk)
                    status = deflate(&stream, Z_FINISH)
                    guard status == Z_OK || status == Z_STREAM_END else { throw Failure(code: status) }
                    output.append(out.baseAddress!, count: chunk - Int(stream.avail_out))
                }
            } while status != Z_STREAM_END
        }
        return output
    }
}

/// Gzip written as it goes: input is compressed in 64 KB runs and the output handed to `sink`, so
/// the whole input never has to be in memory. Same zlib settings as `Gzip.compress`; zlib's output
/// does not depend on how the input is split when nothing is flushed before the end, so the bytes
/// equal compressing everything at once (`BackupStreamWriterTests` checks it).
package final class GzipStreamWriter {
    private static let chunk = 64 * 1024
    private var stream = z_stream()
    private let sink: (Data) throws -> Void
    private var pending = Data()
    private var output = [UInt8](repeating: 0, count: GzipStreamWriter.chunk)
    private var finished = false

    package init(sink: @escaping (Data) throws -> Void) throws {
        self.sink = sink
        guard deflateInit2_(
            &stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, 15 + 16, 8, Z_DEFAULT_STRATEGY,
            ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)
        ) == Z_OK else {
            throw Gzip.Failure(code: -1)
        }
        pending.reserveCapacity(Self.chunk * 2)
    }

    deinit {
        deflateEnd(&stream)
    }

    package func write(_ data: Data) throws {
        precondition(!finished, "write after finish")
        pending.append(data)
        if pending.count >= Self.chunk {
            try deflatePending(finish: false)
        }
    }

    /// Compresses what is left and writes the gzip trailer.
    package func finish() throws {
        guard !finished else { return }
        try deflatePending(finish: true)
        finished = true
    }

    private func deflatePending(finish: Bool) throws {
        let chunk = Self.chunk
        let flush = finish ? Z_FINISH : Z_NO_FLUSH
        var input = pending
        pending.removeAll(keepingCapacity: true)
        try input.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
            stream.next_in = raw.bindMemory(to: Bytef.self).baseAddress
            stream.avail_in = uInt(raw.count)
            defer { stream.next_in = nil }
            while true {
                var status: Int32 = Z_OK
                let produced = try output.withUnsafeMutableBufferPointer { out -> Int in
                    stream.next_out = out.baseAddress
                    stream.avail_out = uInt(chunk)
                    status = deflate(&stream, flush)
                    // Z_BUF_ERROR without finishing: the input is used up and nothing is waiting.
                    let fine = status == Z_OK || status == Z_STREAM_END || (!finish && status == Z_BUF_ERROR)
                    guard fine else { throw Gzip.Failure(code: status) }
                    return chunk - Int(stream.avail_out)
                }
                if produced > 0 {
                    try sink(Data(output[0 ..< produced]))
                }
                if finish ? status == Z_STREAM_END : produced < chunk {
                    return
                }
            }
        }
    }
}
