#if DEBUG
    import Foundation
    import MangaData
    import MediaCore
    import SourceRuntime

    /// For the simulator and screenshots (debug builds only): `-uitest-servers <page>` adds a Suwayomi server and a
    /// Jellyfin server, both named "Mac", at `http://127.0.0.1:8765` (a local mock answers there when one runs; the
    /// lists show without it), then opens a page:
    /// - `manga`: Manga › Browse › Sources (the server's sources, Connect a Suwayomi server);
    /// - `manga-browse`: Manga › Browse (the sources grouped under the server);
    /// - `source`: the server's first source, pushed on the Browse tab;
    /// - `tv` / `anime`: that mode's Sources list, pushed on Browse (the server listed with the sources);
    /// - `library`: Movies & TV › Library with the "Mac" chip picked (the server's own library), one title saved.
    @MainActor
    enum ServersDebugSeed {
        static let argument = "-uitest-servers"
        static let base = "http://127.0.0.1:8765"

        // swiftlint:disable:next function_body_length
        static func runIfRequested(app: AppModel) async {
            let arguments = ProcessInfo.processInfo.arguments
            guard let index = arguments.firstIndex(of: argument) else { return }
            let page = arguments.indices.contains(index + 1) ? arguments[index + 1] : "manga"
            let serverID = SuwayomiRules.serverID(url: base, user: "")
            let sources = [
                SuwayomiSourceInfo(
                    id: "2499283573021220255", name: "MangaDex", lang: "en", displayName: "MangaDex (EN)",
                    iconURL: nil, isNSFW: false, supportsLatest: true
                ),
                SuwayomiSourceInfo(
                    id: "1998944621602463790", name: "Comick", lang: "en", displayName: "Comick (EN)",
                    iconURL: nil, isNSFW: false, supportsLatest: true
                ),
                SuwayomiSourceInfo(
                    id: "6400665728063187402", name: "Rawkuma", lang: "ja", displayName: "Rawkuma (JA)",
                    iconURL: nil, isNSFW: false, supportsLatest: true
                ),
            ]
            await app.suwayomi.debugSeed(SuwayomiServerRecord(
                serverID: serverID, name: "Mac", url: base, userName: "", addedAt: 0, sources: sources
            ))
            let jellyfinSource = JellyfinServer.sourceID(serverID: "debugmac", userID: "u1")
            app.media.jellyfin.debugSeed(JellyfinServerRecord(
                sourceID: jellyfinSource, kind: .jellyfin, serverID: "debugmac", name: "Mac", url: base,
                userID: "u1", userName: "me", addedAt: 0
            ))
            let modes = MediaModeStore.shared
            modes.featureEnabled = true
            try? await Task.sleep(for: .milliseconds(600))
            switch page {
            case "tv", "library":
                _ = modes.select(.moviesTV)
            case "anime":
                _ = modes.select(.anime)
            default:
                _ = modes.select(.manga)
            }
            try? await Task.sleep(for: .milliseconds(600))
            switch page {
            case "library":
                await saveOne(app: app, sourceID: jellyfinSource)
                UserDefaults.standard.set(
                    LibrarySourceFilter.server(jellyfinSource).rawValue,
                    forKey: MediaLibraryDisplayKeys.source(.moviesTV)
                )
                modes.libraryChanged()
                MediaTabSwitch.request(.library)
            case "manga":
                MediaTabSwitch.request(.browse)
                try? await Task.sleep(for: .milliseconds(400))
                MediaTabSwitch.shared.requestedRoute = .mangaSources
            case "source":
                MediaTabSwitch.request(.browse)
                try? await Task.sleep(for: .milliseconds(400))
                let id = SuwayomiRules.sourceID(serverID: serverID, remoteSourceID: sources[0].id)
                MediaTabSwitch.shared.requestedRoute = .source(id: id, listing: .popular)
            case "tv", "anime":
                MediaTabSwitch.request(.browse)
                try? await Task.sleep(for: .milliseconds(400))
                MediaTabSwitch.shared.requestedRoute = .mediaSourcesSection(.sources)
            default:
                MediaTabSwitch.request(.browse)
            }
        }

        /// One of the mock's movies in the library, so the chip's grid shows the In library mark.
        private static func saveOne(app: AppModel, sourceID: Int64) async {
            var record = MediaRecord(kind: .movie, sourceID: sourceID, url: "m2", title: "Big Buck Bunny")
            record.thumbnailURL = "\(base)/Items/m2/Images/Primary?tag=t"
            guard let id = try? await app.database.networkToLocalMedia(record).id else { return }
            try? await app.database.setMediaFavorite(mediaID: id, true)
        }
    }
#endif
