import MediaCore
import SwiftUI

/// Sources: where streams come from, as big cards in plain words (each with what it's for, its live status and Add);
/// tapping a card opens that section's page. Replaces the old Sources · Add-ons · Servers tabs.
struct MediaExtensionsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var model = MediaExtensionsModel()
    @Environment(\.navigate) private var navigate
    @State private var initialSegment: MediaSourcesSectionPage.Segment?
    @State private var addingRepo = false
    @State private var addingAddon = false
    @State private var addingPlugin = false
    @State private var addingServer = false
    /// In a sheet (onboarding) it has Done; pushed on a tab, Back.
    private let showsDone: Bool

    /// Opens that section straight away (onboarding's "add a source" step).
    init(initialSegment: MediaSourcesSectionPage.Segment? = nil, showsDone: Bool = true) {
        _initialSegment = State(initialValue: initialSegment)
        self.showsDone = showsDone
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                card(
                    systemImage: "shippingbox.fill",
                    color: .orange,
                    title: "Sources",
                    purpose: "Anime and manga websites, installed from repositories",
                    status: sourcesStatus,
                    addTitle: "Add repository",
                    add: { addingRepo = true },
                    open: { navigate(.mediaSourcesSection(.sources)) }
                )
                card(
                    systemImage: "puzzlepiece.extension.fill",
                    color: .purple,
                    title: "Stremio add-ons",
                    purpose: "Streams for movies, shows and anime from Stremio add-ons",
                    status: addonsStatus,
                    addTitle: "Add add-on",
                    add: { addingAddon = true },
                    open: { navigate(.mediaSourcesSection(.addons)) }
                )
                NavigationLink {
                    NuvioPluginsView()
                } label: {
                    cardBody(
                        systemImage: "puzzlepiece.fill",
                        color: .indigo,
                        title: "Plugins (Nuvio & SkyStream)",
                        purpose: "Extra stream finders for movies, shows and anime",
                        status: pluginsStatus,
                        addTitle: "Add repository",
                        add: { addingPlugin = true }
                    )
                }
                .buttonStyle(.plain)
                card(
                    systemImage: "server.rack",
                    color: .teal,
                    title: "Your servers & folders",
                    purpose: "Your own Jellyfin, Emby, NAS/PC folders (WebDAV, SMB), videos on this device, or Suwayomi server for manga",
                    status: serversStatus,
                    addTitle: "Add server",
                    add: { addingServer = true },
                    open: { navigate(.mediaSourcesSection(.servers)) }
                )
                if app.suwayomi.servers.isEmpty {
                    SuwayomiExplainer()
                        .padding(.horizontal, 16)
                        .padding(.top, -4)
                }
                NavigationLink {
                    StreamingSetupView()
                } label: {
                    cardBody(
                        systemImage: "bolt.horizontal.fill",
                        color: .green,
                        title: "Streaming setup",
                        purpose: "Torrent streaming, TorBox and Real-Debrid (debrid)",
                        status: streamingStatus,
                        addTitle: nil,
                        add: nil
                    )
                }
                .buttonStyle(.plain)
            }
            .padding(16)
        }
        .themedBackground()
        .navigationTitle("Sources")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsDone {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    let mode = MediaModeStore.shared.mode
                    navigate(.manageSources(mode == .manga ? .anime : mode))
                } label: {
                    Image(systemName: "slider.horizontal.3")
                }
                .accessibilityLabel("Manage sources")
            }
        }
        .onAppear {
            if let segment = initialSegment {
                initialSegment = nil
                navigate(.mediaSourcesSection(segment))
            }
        }
        .task {
            await app.media.stremio.start()
            await model.refresh(hub: app.media, reload: false)
        }
        .sheet(isPresented: $addingRepo) {
            NavigationStack {
                MediaRepositoriesView { Task { await model.refresh(hub: app.media, reload: true) } }
            }
        }
        .sheet(isPresented: $addingAddon) { StremioAddAddonSheet() }
        .sheet(isPresented: $addingPlugin) { NuvioAddRepositorySheet() }
        .sheet(isPresented: $addingServer) { MediaServerAddSheet() }
    }

    // MARK: Status lines

    private var sourcesStatus: Status {
        let installed = model.installed.count
        guard installed > 0 else {
            return Status(text: model.loading ? "Checking…" : "None yet: add a repository, then install its sources")
        }
        let updates = model.updates.count
        return Status(
            text: "\(installed) installed" + (updates > 0 ? " · \(updates) update\(updates == 1 ? "" : "s")" : ""),
            highlighted: updates > 0
        )
    }

    private var addonsStatus: Status {
        let count = app.media.stremio.addons.count
        guard app.media.stremio.hasStreamAddons else {
            return Status(text: "No stream add-on yet: paste an add-on's install link")
        }
        return Status(text: "\(count) add-on\(count == 1 ? "" : "s")")
    }

    private var pluginsStatus: Status {
        let plugins = app.media.plugins
        let repos = plugins.repos.count
        guard repos > 0 else { return Status(text: "None yet: paste a plugin repository's link") }
        var seen = Set<String>()
        let providers = (plugins.providers(.movie) + plugins.providers(.tv)).filter { seen.insert($0.key).inserted }
        return Status(
            text: "\(repos) repositor\(repos == 1 ? "y" : "ies") · "
                + "\(providers.count) provider\(providers.count == 1 ? "" : "s")"
        )
    }

    private var serversStatus: Status {
        let servers = app.media.jellyfin.servers
        let shares = app.media.shares.shares
        let suwayomi = app.suwayomi.servers
        guard !servers.isEmpty || !shares.isEmpty || !suwayomi.isEmpty else {
            return Status(text: "None yet: sign in to your server or add a shared folder")
        }
        var parts: [String] = []
        if servers.count == 1, let server = servers.first {
            let kind = server.kind.name
            parts.append(app.media.jellyfin.isSignedIn(server) ? "\(kind) · Signed in" : "\(kind) · Signed out")
        } else if servers.count > 1 {
            parts.append("\(servers.count) servers")
        }
        if !shares.isEmpty {
            parts.append("\(shares.count) folder\(shares.count == 1 ? "" : "s")")
        }
        if !suwayomi.isEmpty {
            parts.append(suwayomi.count == 1 ? "Suwayomi" : "\(suwayomi.count) Suwayomi servers")
        }
        return Status(text: parts.joined(separator: " · "))
    }

    private var streamingStatus: Status {
        let torrents = TorrentSettings.shared.enabled ? "Torrents on" : "Torrents off"
        let torbox = TorBoxService.shared.connected ? "TorBox connected" : "TorBox not set up"
        let realdebrid = RealDebridService.shared.connected ? "Real-Debrid connected" : "Real-Debrid not set up"
        return Status(text: "\(torrents) · \(torbox) · \(realdebrid)")
    }

    struct Status {
        var text: String
        var highlighted = false
    }

    // MARK: Cards

    private func card(
        systemImage: String,
        color: Color,
        title: String,
        purpose: String,
        status: Status,
        addTitle: String?,
        add: (() -> Void)?,
        open: @escaping () -> Void
    ) -> some View {
        Button(action: open) {
            cardBody(
                systemImage: systemImage,
                color: color,
                title: title,
                purpose: purpose,
                status: status,
                addTitle: addTitle,
                add: add
            )
        }
        .buttonStyle(.plain)
    }

    private func cardBody(
        systemImage: String,
        color: Color,
        title: String,
        purpose: String,
        status: Status,
        addTitle: String?,
        add: (() -> Void)?
    ) -> some View {
        HStack(alignment: .top, spacing: 14) {
            SettingsIcon(systemImage: systemImage, color: color, size: 44)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline).foregroundStyle(.primary)
                Text(purpose)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(status.text)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(status.highlighted ? Color.accentColor : .secondary)
                    .padding(.top, 2)
                if let addTitle, let add {
                    Button(action: add) {
                        Label(addTitle, systemImage: "plus")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                    .padding(.top, 6)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .padding(.top, 4)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens \(title)")
    }
}

/// Streaming setup: torrent streaming, TorBox and Real-Debrid, one tap each.
struct StreamingSetupView: View {
    var body: some View {
        List {
            Section {
                NavigationLink {
                    TorrentSettingsView()
                } label: {
                    row(
                        "Torrent streaming",
                        "Peer-to-peer streams from add-ons and plugins",
                        "arrow.down.circle.fill",
                        .orange
                    )
                }
                NavigationLink {
                    TorBoxSettingsView()
                } label: {
                    row("TorBox", "A debrid service: cached torrents play as fast web streams", "bolt.fill", .green)
                }
                NavigationLink {
                    RealDebridSettingsView()
                } label: {
                    row(
                        "Real-Debrid",
                        "A debrid service: cached torrents play as fast web streams",
                        "bolt.fill",
                        .green
                    )
                }
            } footer: {
                Text("Torrents are listed after web and debrid streams; one plays only when you pick it.")
            }
            .themedRows()
        }
        .themedBackground()
        .navigationTitle("Streaming setup")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ title: String, _ detail: String, _ image: String, _ color: Color) -> some View {
        HStack(spacing: 12) {
            SettingsIcon(systemImage: image, color: color)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// A section's "what is this / how to start" when it is empty.
struct SourcesHubExplainer: View {
    let systemImage: String
    let text: String

    var body: some View {
        Section {
            Label {
                Text(text).font(.subheadline).foregroundStyle(.secondary)
            } icon: {
                Image(systemName: systemImage).foregroundStyle(Color.accentColor)
            }
        }
        .themedRows()
    }
}
