import ActivityKit
import Foundation

/// A download's Live Activity: the lock screen and Dynamic Island show the title, its progress and the speed,
/// and the app updates it as the download moves. Started when a download starts, ended when it finishes, fails
/// or pauses. Shared between the app (which starts it) and the widget extension (which draws it).
public struct DownloadActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable, Sendable {
        /// 0…1 downloaded.
        public var progress: Double
        /// "2.4 MB/s", when the speed is known.
        public var speed: String?
        /// "3 min left", when the time left is known.
        public var timeLeft: String?

        public init(progress: Double, speed: String? = nil, timeLeft: String? = nil) {
            self.progress = progress
            self.speed = speed
            self.timeLeft = timeLeft
        }
    }

    /// The download's queue id (`MediaDownloadItem.id`).
    public var downloadID: String
    public var title: String

    public init(downloadID: String, title: String) {
        self.downloadID = downloadID
        self.title = title
    }
}
