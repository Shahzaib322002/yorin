import Foundation
import MediaCore

/// Subtitles from outside the stream: a file the viewer loads ("Load subtitle file…", like Stremio) and SubtitleCat,
/// searched beside OpenSubtitles. Both join `allSubtitleTracks`, so the delay, sync and style work on them as on any
/// track; both are kept for the episode while the player is open.
extension PlayerModel {
    /// One client for the app: its cache spans episodes and players, its queue keeps requests one at a time.
    static let subtitleCat = SubtitleCatClient(http: URLSessionMediaHTTP(), userAgent: subtitleCatUserAgent)

    nonisolated static var subtitleCatUserAgent: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        return "Yorin/\(version) (+https://yorin.app)"
    }

    // MARK: Loaded files

    /// Reads a picked file (a zip gives its first subtitle), keeps a copy in the temporary folder and shows it as
    /// "Custom · <name>" at once.
    func loadSubtitleFile(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped {
                url.stopAccessingSecurityScopedResource()
            }
        }
        do {
            let name = url.lastPathComponent
            var (data, fileName) = try (Data(contentsOf: url), name)
            if SubtitleFiles.fileExtension(name) == "zip" {
                // The app's own reader (Local comics) opens the zip.
                let archive = try ZipArchive(data: data)
                guard let entry = SubtitleFiles.entryInZip(archive.entries.map(\.name)) else {
                    flash("No subtitle file in \(name)")
                    return
                }
                data = try archive.data(for: entry)
                fileName = (entry as NSString).lastPathComponent
            }
            guard SubtitleFiles.isSupported(fileName), SubtitleFiles.fileExtension(fileName) != "zip" else {
                flash("\(fileName) isn't a subtitle file")
                return
            }
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("custom-subtitles")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let copy = folder.appendingPathComponent("\(UUID().uuidString)-\(fileName)")
            try data.write(to: copy, options: .atomic)
            let ref = SubtitleRef(
                url: copy.absoluteString,
                label: SubtitleFiles.label(fileName: fileName),
                lang: SubtitleFiles.language(fileName: fileName),
                format: SubtitleFiles.format(fileName: fileName)
            )
            customSubtitles.append(ref)
            chooseSubtitle(ref)
            flash("Subtitles: \(fileName)")
        } catch {
            flash("Couldn't open \(url.lastPathComponent)")
        }
    }

    // MARK: Online, filtered by language

    /// OpenSubtitles results in the subtitle languages (all of them with "Show all languages").
    var shownOnlineSubtitles: [SubtitleRef] {
        SubtitleLanguages.filter(
            onlineSubtitles,
            languages: settings.subtitleLanguages,
            showAll: showAllSubtitleLanguages
        )
    }

    /// The languages of an opened SubtitleCat release, filtered the same way.
    func shownCatDownloads(_ release: SubtitleCat.Release) -> [SubtitleCat.Download]? {
        guard let downloads = catDownloads[release.pageURL] else { return nil }
        guard !showAllSubtitleLanguages, !settings.subtitleLanguages.isEmpty else { return downloads }
        return downloads.filter { download in
            settings.subtitleLanguages.contains { MediaLanguage.matches($0, download.code) }
        }
    }

    // MARK: SubtitleCat

    /// "Show S01E05" or the movie's title.
    var subtitleCatQuery: String {
        let ref = onlineEpisodeRef
        return SubtitleCat.query(title: session.title, season: ref.season, episode: ref.episode)
    }

    /// Searches SubtitleCat once per episode (only when the viewer asks: the panel's SubtitleCat button).
    func searchSubtitleCat() async {
        guard catState == .idle || catError != nil else { return }
        let episodeID = episode.id
        catState = .loading
        catError = nil
        do {
            let releases = try await Self.subtitleCat.search(subtitleCatQuery)
            guard episode.id == episodeID else { return }
            catReleases = Array(releases.prefix(20))
        } catch {
            guard episode.id == episodeID else { return }
            catError = error.localizedDescription
        }
        catState = .loaded
    }

    /// The languages a release has ready, fetched when the viewer opens it.
    func openCatRelease(_ release: SubtitleCat.Release) async {
        guard catDownloads[release.pageURL] == nil else { return }
        do {
            catDownloads[release.pageURL] = try await Self.subtitleCat.downloads(release)
        } catch {
            catDownloads[release.pageURL] = []
            flash("SubtitleCat: \(error.localizedDescription)")
        }
    }

    /// Adds a SubtitleCat language as a track and shows it.
    func chooseCat(_ download: SubtitleCat.Download, release: SubtitleCat.Release) {
        let ref = SubtitleCat.ref(download, release: release)
        if !catSubtitles.contains(ref) {
            catSubtitles.append(ref)
        }
        chooseSubtitle(ref)
    }
}
