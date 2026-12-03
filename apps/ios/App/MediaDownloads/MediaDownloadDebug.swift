#if DEBUG
    import Foundation

    /// Downloads for the simulator and screenshots (debug builds only):
    /// - `-uitest-media-download` makes the show page download its movie, or its first two episodes, once loaded
    ///   (with `-uitest-tv-open movie/tt1375666` for the fixture add-on, or `-uitest-media-detail` for the demo);
    /// - `-uitest-video-downloads` opens Video downloads;
    /// - `-uitest-downloads-any-network` turns Download only on Wi-Fi off (the simulator can look expensive);
    /// - `-uitest-media-play-on-open` plays the page's title, `-uitest-offline` fails every stream lookup.
    @MainActor
    enum MediaDownloadDebug {
        private static var arguments: [String] {
            ProcessInfo.processInfo.arguments
        }

        static var downloadsOnOpen: Bool {
            arguments.contains("-uitest-media-download")
        }

        /// `-uitest-media-play-on-open`: the show page presses Play once loaded (any title).
        static var playsOnOpen: Bool {
            arguments.contains("-uitest-media-play-on-open")
        }

        /// `-uitest-offline`: the player's source lookups fail as they would in airplane mode.
        static var offline: Bool {
            arguments.contains("-uitest-offline")
        }

        static func runIfRequested() async {
            if arguments.contains("-uitest-downloads-any-network") {
                MediaDownloadSettings.shared.wifiOnly = false
            }
            guard arguments.contains("-uitest-video-downloads") else { return }
            MediaModeStore.shared.featureEnabled = true
            try? await Task.sleep(for: .milliseconds(800))
            MediaTabSwitch.shared.requestedRoute = .videoDownloads
        }
    }
#endif
