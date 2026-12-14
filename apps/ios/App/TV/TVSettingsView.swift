import SwiftUI

/// Settings (design §9): the Yorin account, Receive from iPhone, Playback, Trackers, Sources and servers, Storage and
/// About. Each group is a focus section of rows; Playback and Trackers open their own pages.
struct TVSettingsView: View {
    @Environment(TVModel.self) private var model
    @Environment(\.tvOpenSetup) private var open
    @State private var page: Page?
    @State private var cacheBytes = 0
    @State private var cacheCleared = false
    @State private var readingMode = TVReaderSettings.defaultMode

    enum Page: Hashable {
        case playback, trackers, sources
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: TVTheme.space5) {
                TVHeader(title: "Settings")
                accountSection
                group("Library") {
                    TVListRow(
                        id: "settings.receive", title: "Receive from iPhone",
                        detail: "Library, add-ons, sources and tracker logins, from Settings › Send to TV",
                        systemImage: "iphone.and.arrow.forward"
                    ) { open(.receive) }
                }
                group("Watching") {
                    TVListRow(
                        id: "settings.playback", title: "Playback", detail: playbackSummary,
                        systemImage: "play.rectangle"
                    ) { page = .playback }
                    TVListRow(
                        id: "settings.trackers", title: "Trackers", detail: trackerSummary,
                        systemImage: "chart.line.uptrend.xyaxis"
                    ) { page = .trackers }
                    TVListRow(
                        id: "settings.sources", title: "Sources and servers", detail: sourcesSummary,
                        systemImage: "point.3.connected.trianglepath.dotted"
                    ) { page = .sources }
                }
                group("Reading") {
                    TVChoiceRow(
                        id: "settings.readingMode",
                        title: "Reading direction",
                        detail: "How manga opens, unless a title has its own",
                        choices: TVReaderSettings.modes,
                        selection: readingMode.isWebtoon ? .webtoon : readingMode,
                        label: TVReaderSettings.title
                    ) {
                        readingMode = $0
                        TVReaderSettings.defaultMode = $0
                    }
                }
                group("Storage") {
                    TVListRow(
                        id: "settings.cache", title: "Clear image cache",
                        detail: cacheCleared ? "Cleared" : ByteCountFormatter.string(
                            fromByteCount: Int64(cacheBytes), countStyle: .file
                        ),
                        systemImage: "trash"
                    ) {
                        Task {
                            await TVImagePipeline.shared.clearDiskCache()
                            cacheBytes = await TVImagePipeline.shared.diskSize()
                            cacheCleared = true
                        }
                    }
                    TVNote(
                        text: "Apple TV can clear Yorin's storage when space runs low. Signing in keeps your library "
                            + "in the cloud, so it comes back by itself.",
                        systemImage: "externaldrive.badge.exclamationmark"
                    )
                }
                group("About") {
                    TVListRow(
                        id: "settings.about", title: "Yorin for Apple TV", detail: aboutDetail,
                        trailing: version
                    ) {}
                }
            }
            .padding(.leading, TVTheme.contentInset)
            .padding(.trailing, TVTheme.safeSide)
            .padding(.vertical, TVTheme.safeVertical)
            .frame(maxWidth: 1700, alignment: .leading)
        }
        .modifier(TVRestoreFocus(target: .item(model.account.isSignedIn ? "settings.account" : "settings.signin")))
        .navigationDestination(item: $page) { page in
            switch page {
            case .playback: TVPlaybackSettingsView()
            case .trackers: TVTrackersView()
            case .sources: TVSourcesView()
            }
        }
        .task { cacheBytes = await TVImagePipeline.shared.diskSize() }
        #if DEBUG
            .task {
                guard TVSeed.enabled else { return }
                switch TVSeed.page {
                case "playback": page = .playback
                case "trackers": page = .trackers
                case "trakt-login": open(.trakt)
                case "simkl-login": open(.simkl)
                default: break
                }
            }
        #endif
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? ""
        let build = info?["CFBundleVersion"] as? String ?? ""
        return build.isEmpty ? short : "\(short) (\(build))"
    }

    private var aboutDetail: String {
        "Based on Mihon (Apache-2.0) · MPVKit"
    }

    private var playbackSummary: String {
        [PlayerEnginePreference.current.title, TVPlayerSettings.qualityTitle(TVPlayerSettings.quality)]
            .joined(separator: "  ·  ")
    }

    private var trackerSummary: String {
        _ = model.loginRevision
        let names = [TrackerID.aniList, .myAnimeList, .kitsu, .trakt, .simkl]
            .filter { model.tracking.isLoggedIn($0) }.map(\.name)
        return names.isEmpty ? "Not signed in to any" : names.joined(separator: ", ")
    }

    private var sourcesSummary: String {
        let sources = model.media.sources.count
        let servers = model.servers.servers.count
        return "\(sources) source\(sources == 1 ? "" : "s")  ·  \(servers) server\(servers == 1 ? "" : "s")"
    }

    private func group(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: TVTheme.space2) {
            TVSectionTitle(text: title)
            content()
        }
        .focusSection()
    }

    @ViewBuilder
    private var accountSection: some View {
        let account = model.account
        group("Yorin account") {
            if account.isSignedIn {
                TVListRow(
                    id: "settings.account", title: "Signed in as \(account.displayName)", detail: statusLine,
                    systemImage: "person.crop.circle", first: true
                ) {}
                TVListRow(
                    id: "settings.sync", title: "Sync now", detail: "Library and progress with your other devices",
                    systemImage: "arrow.triangle.2.circlepath"
                ) { Task { await account.sync(model: model, reason: "manual") } }
                TVListRow(
                    id: "settings.signout",
                    title: "Sign out",
                    systemImage: "rectangle.portrait.and.arrow.right"
                ) {
                    Task { await account.signOut(model: model) }
                }
            } else {
                TVListRow(
                    id: "settings.signin", title: "Sign in with your phone",
                    detail: account.isAvailable ? "Optional. Syncs your library and progress with your iPhone."
                        : "This build has no Yorin account configured.",
                    systemImage: "qrcode", first: true
                ) {
                    if account.isAvailable {
                        open(.signIn)
                    }
                }
            }
        }
    }

    private var statusLine: String {
        let account = model.account
        if account.isSyncing {
            return "Syncing…"
        }
        if account.isHeld {
            return "Your account is on the closed beta's waitlist."
        }
        if let error = account.lastError {
            return error
        }
        if let last = account.lastSync {
            return "Last synced \(last.formatted(.relative(presentation: .named)))"
        }
        return "Not synced yet"
    }
}
