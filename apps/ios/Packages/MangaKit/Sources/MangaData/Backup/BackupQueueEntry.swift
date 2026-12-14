import Foundation

/// Top-level 7704: one series of the Binge queue, in queue order, with its chapters a day
/// (`docs/reading-plan.md`). Stock Mihon, J2K and Aniyomi skip it.
public struct BackupQueueEntry: Equatable, Sendable {
    public var source: Int64
    public var url: String
    /// 1...20, or 0 when the series isn't in today's plan.
    public var dailyCount: Int

    public init(source: Int64, url: String, dailyCount: Int = 0) {
        self.source = source
        self.url = url
        self.dailyCount = dailyCount
    }

    init(protobuf data: Data) throws {
        source = 0
        url = ""
        dailyCount = 0
        var reader = Protobuf.Reader(data)
        for (field, value) in try reader.fields() {
            switch field {
            case 1: source = value.int64
            case 2: url = value.string
            case 3: dailyCount = value.int
            default: break
            }
        }
    }

    func protobuf() -> Data {
        var writer = Protobuf.Writer()
        writer.int(1, source, always: true)
        writer.string(2, url, always: true)
        writer.int(3, dailyCount)
        return writer.data
    }

    /// A restore keeps the union of both queues: the device's own first, in its order, then the
    /// backup's others in theirs. A count fills in only where the device has none.
    public static func merged(local: [BackupQueueEntry], backup: [BackupQueueEntry]) -> [BackupQueueEntry] {
        var result = local
        var index: [String: Int] = [:]
        for (position, entry) in result.enumerated() {
            index["\(entry.source)\n\(entry.url)"] = position
        }
        for entry in backup where !entry.url.isEmpty {
            let key = "\(entry.source)\n\(entry.url)"
            if let position = index[key] {
                if result[position].dailyCount < 1, entry.dailyCount >= 1 {
                    result[position].dailyCount = entry.dailyCount
                }
            } else {
                index[key] = result.count
                result.append(entry)
            }
        }
        return result
    }
}
