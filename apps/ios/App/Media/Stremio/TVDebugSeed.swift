#if DEBUG
    import Foundation
    import MangaData

    /// Movies & TV for the simulator and screenshots (debug builds only):
    /// - `-uitest-tv` turns the feature on, switches to Movies & TV and opens Browse › Discover; it also installs the
    ///   fixture add-on ("Test Streams", `-stremio-fixture`);
    /// - `-uitest-tv-open movie/tt1375666` (any Stremio url) opens that title's page;
    /// - `-uitest-tv-tab "Cast"` picks a tab there, `-uitest-tv-picker` opens the source picker, `-uitest-tv-tracking`
    ///   the tracking sheet;
    /// - `-uitest-tv-addons` opens Extensions & Add-ons › Add-ons.
    @MainActor
    enum TVDebugSeed {
        static let argument = "-uitest-tv"

        private static var arguments: [String] {
            ProcessInfo.processInfo.arguments
        }

        static func value(after flag: String) -> String? {
            guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
            return arguments[index + 1]
        }

        static var opensAddons: Bool {
            arguments.contains("-uitest-tv-addons")
        }

        static var opensPicker: Bool {
            arguments.contains("-uitest-tv-picker")
        }

        static var opensTracking: Bool {
            arguments.contains("-uitest-tv-tracking")
        }

        static var tab: ShowTab? {
            value(after: "-uitest-tv-tab").flatMap(ShowTab.init(rawValue:))
        }

        static func runIfRequested(app: AppModel) async {
            guard arguments.contains(argument) else { return }
            let modes = MediaModeStore.shared
            modes.featureEnabled = true
            modes.select(.moviesTV)
            DiscoverPreferences.shared.browseSegment = 0
            await app.media.stremio.start()
            MediaTabSwitch.request(.browse)
            if let url = value(after: "-uitest-tv-open") {
                try? await Task.sleep(for: .milliseconds(600))
                MediaTabSwitch.shared.requestedRoute = .mediaDetail(MediaTarget(
                    sourceID: MediaRecord.stremioSourceID,
                    url: url,
                    title: "",
                    kind: url.hasPrefix("movie/") ? .movie : .tv
                ))
            }
        }
    }
#endif
