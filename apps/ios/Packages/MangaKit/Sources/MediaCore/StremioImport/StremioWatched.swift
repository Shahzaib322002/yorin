import Compression
import Foundation

public extension StremioImportRules {
    struct Video: Equatable, Sendable {
        public var id: String
        public var season: Int?
        public var episode: Int?
        public var released: String?

        public init(id: String, season: Int? = nil, episode: Int? = nil, released: String? = nil) {
            self.id = id
            self.season = season
            self.episode = episode
            self.released = released
        }
    }

    /// Stremio's order: season, episode, released; no season-and-episode first, then no release date first.
    static func sortVideos(_ videos: [Video]) -> [Video] {
        videos.enumerated().sorted { lhs, rhs in
            let left = SortKey(lhs.element), right = SortKey(rhs.element)
            if let result = precedes(left.season, right.season) {
                return result
            }
            if let result = precedes(left.episode, right.episode) {
                return result
            }
            if let result = precedes(left.released, right.released) {
                return result
            }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    private struct SortKey {
        var season: Int?
        var episode: Int?
        var released: String?

        init(_ video: Video) {
            season = video.episode != nil ? video.season : nil
            episode = video.season != nil ? video.episode : nil
            released = video.released
        }
    }

    /// Nil sorts first; nil result when equal.
    private static func precedes<T: Comparable>(_ lhs: T?, _ rhs: T?) -> Bool? {
        switch (lhs, rhs) {
        case (nil, nil): nil
        case (nil, _): true
        case (_, nil): false
        case let (left?, right?): left == right ? nil : left < right
        }
    }

    /// The watched ids of `videos` from a `watched` field `anchorId:anchorLength:base64(zlib(bits))`, in sorted
    /// order, bits least significant first; empty when the anchor isn't in the list, nil when it is malformed.
    static func decodeWatched(_ field: String, videos: [Video]) -> [String]? {
        let parts = field.components(separatedBy: ":")
        guard parts.count >= 3 else { return nil }
        let lengthText = parts[parts.count - 2]
        guard !lengthText.isEmpty, lengthText.allSatisfy({ $0.isASCII && $0.isNumber }),
              let anchorLength = Int(lengthText) else { return nil }
        let anchor = parts.dropLast(2).joined(separator: ":")
        guard let bytes = inflate(parts[parts.count - 1]) else { return nil }
        let ids = sortVideos(videos).map(\.id)
        guard anchorLength != 0, let anchorIndex = ids.firstIndex(of: anchor) else { return [] }
        let offset = anchorLength - anchorIndex - 1
        return ids.enumerated().compactMap { index, id in
            let bit = index + offset
            guard bit >= 0, bit < bytes.count * 8 else { return nil }
            return (bytes[bit / 8] >> UInt8(bit % 8)) & 1 == 1 ? id : nil
        }
    }

    /// How many episodes a `watched` field marks (its set bits), without a video list; nil when malformed. For the
    /// preview, which would otherwise need every show's episode list.
    static func watchedCount(_ field: String) -> Int? {
        let parts = field.components(separatedBy: ":")
        guard parts.count >= 3, let bytes = inflate(parts[parts.count - 1]) else { return nil }
        return bytes.reduce(0) { $0 + $1.nonzeroBitCount }
    }

    /// Base64 of a zlib stream, inflated; nil when either is malformed or truncated.
    internal static func inflate(_ encoded: String) -> [UInt8]? {
        var text = encoded
        while text.count % 4 != 0 {
            text += "="
        }
        guard let data = Data(base64Encoded: text), data.count > 2 else { return nil }
        let bytes = [UInt8](data)
        // zlib header: deflate method, and the 16-bit header is a multiple of 31; no preset dictionary.
        guard bytes[0] & 0x0F == 8, (Int(bytes[0]) << 8 | Int(bytes[1])) % 31 == 0, bytes[1] & 0x20 == 0 else {
            return nil
        }
        return rawInflate(Array(bytes.dropFirst(2)))
    }

    private static func rawInflate(_ input: [UInt8]) -> [UInt8]? {
        let capacity = 4096
        let scratch = UnsafeMutablePointer<UInt8>.allocate(capacity: capacity)
        defer { scratch.deallocate() }
        let streamPointer = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { streamPointer.deallocate() }
        guard compression_stream_init(streamPointer, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB)
            != COMPRESSION_STATUS_ERROR else { return nil }
        defer { compression_stream_destroy(streamPointer) }
        var output: [UInt8] = []
        return input.withUnsafeBufferPointer { source -> [UInt8]? in
            guard let base = source.baseAddress else { return nil }
            streamPointer.pointee.src_ptr = base
            streamPointer.pointee.src_size = source.count
            streamPointer.pointee.dst_ptr = scratch
            streamPointer.pointee.dst_size = capacity
            while true {
                let status = compression_stream_process(streamPointer, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                switch status {
                case COMPRESSION_STATUS_OK:
                    output.append(contentsOf: UnsafeBufferPointer(
                        start: scratch,
                        count: capacity - streamPointer.pointee.dst_size
                    ))
                    streamPointer.pointee.dst_ptr = scratch
                    streamPointer.pointee.dst_size = capacity
                case COMPRESSION_STATUS_END:
                    output.append(contentsOf: UnsafeBufferPointer(
                        start: scratch,
                        count: capacity - streamPointer.pointee.dst_size
                    ))
                    return output
                default:
                    return nil
                }
            }
        }
    }
}
