import CoreGraphics
import Foundation

#if DEBUG
    /// Page decode measurements in debug builds: printed as `[PageDecode]` lines and kept for tests.
    @MainActor
    enum PageDecodeLog {
        struct Entry: Equatable {
            let page: String
            let original: CGSize
            let decoded: CGSize
            let milliseconds: Double
            let bytes: Int
        }

        private(set) static var entries: [Entry] = []

        static func record(page: String, _ decoded: DecodedPage) {
            let entry = Entry(
                page: page,
                original: decoded.originalSize,
                decoded: decoded.decodedSize,
                milliseconds: decoded.milliseconds,
                bytes: decoded.bytes
            )
            entries.append(entry)
            if entries.count > 200 {
                entries.removeFirst(entries.count - 200)
            }
            print(line(entry))
            if ProcessInfo.processInfo.arguments.contains(StripFrameMonitor.argument),
               let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first,
               let data = (line(entry) + "\n").data(using: .utf8) {
                // Alongside the frame stats, for reading after a UI test.
                let file = caches.appendingPathComponent("page-decode.log")
                if let handle = try? FileHandle(forWritingTo: file) {
                    handle.seekToEndOfFile()
                    handle.write(data)
                    try? handle.close()
                } else {
                    try? data.write(to: file)
                }
            }
        }

        static func line(_ entry: Entry) -> String {
            "[PageDecode] \(entry.page) \(Int(entry.original.width))x\(Int(entry.original.height)) → "
                + "\(Int(entry.decoded.width))x\(Int(entry.decoded.height)) "
                + String(format: "%.1f ms %.1f MB", entry.milliseconds, Double(entry.bytes) / 1_048_576)
        }
    }
#endif
