import MediaCore
import SwiftUI

/// Browse in a media mode. Anime: a Discover · Sources segment (remembered); Sources lists installed media sources,
/// ours apart from those of external repos. Movies & TV: Discover from the add-ons, Sources lists them.
struct MediaBrowseView: View {
    let mode: MediaMode

    @Environment(AppModel.self) private var app
    @Environment(\.navigate) private var navigate
    @State private var showingExtensions = false
    @Bindable private var discover = DiscoverPreferences.shared

    init(mode: MediaMode) {
        self.mode = mode
    }

    private var showsDiscover: Bool {
        mode == .anime && discover.browseSegment == 0
    }

    var body: some View {
        Group {
            if showsDiscover {
                DiscoverView().catalogOpener()
            } else if mode == .moviesTV, discover.browseSegment == 0 {
                TVDiscoverView()
            } else {
                content
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if mode.isMedia {
                Picker("Browse", selection: $discover.browseSegment) {
                    Text("Discover").tag(0)
                    Text("Sources").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
                .accessibilityIdentifier("browse.segment")
            }
        }
        .themedBackground()
        .toolbar {
            if showsDiscover {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { navigate(.schedule) } label: {
                        Image(systemName: "calendar")
                    }
                    .accessibilityLabel("Schedule")
                    .accessibilityIdentifier("discover.schedule")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { showingExtensions = true } label: {
                    Image(systemName: "shippingbox")
                }
                .accessibilityLabel("Extensions & Add-ons")
            }
        }
        .sheet(isPresented: $showingExtensions) {
            NavigationStack { MediaExtensionsView(initialSegment: mode == .moviesTV ? .addons : .sources) }
        }
        .task {
            await app.media.start()
            #if DEBUG
                if mode == .moviesTV, TVDebugSeed.opensAddons {
                    showingExtensions = true
                }
            #endif
        }
    }

    @ViewBuilder
    private var content: some View {
        if mode == .moviesTV {
            StremioSourcesList { showingExtensions = true }
        } else {
            let sources = app.media.sources(for: mode)
            List {
                if sources.isEmpty {
                    Section {
                        ContentUnavailableView {
                            Label("No anime sources yet", systemImage: "play.tv")
                        } description: {
                            Text("Install a source from Extensions & Add-ons to start watching.")
                        } actions: {
                            Button("Extensions & Add-ons") { showingExtensions = true }
                                .buttonStyle(.borderedProminent)
                                .buttonBorderShape(.capsule)
                        }
                        .listRowBackground(Color.clear)
                    }
                }
                section("Our sources", sources.filter(\.isVerified))
                section("From external repos", sources.filter { !$0.isVerified })
                AnimeAddonsSection { showingExtensions = true }
                if !app.media.broken.isEmpty {
                    Section("Need attention") {
                        ForEach(app.media.broken) { broken in
                            Label {
                                VStack(alignment: .leading) {
                                    Text(broken.name)
                                    Text(broken.reason).font(.caption).foregroundStyle(.secondary)
                                }
                            } icon: {
                                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                            }
                        }
                    }
                    .themedRows()
                }
            }
            .listStyle(.insetGrouped)
            .refreshable { await app.media.refresh() }
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ sources: [MediaHub.SourceSummary]) -> some View {
        if !sources.isEmpty {
            Section(title) {
                ForEach(sources) { source in
                    NavigationLink(value: Route.mediaSource(id: source.id)) {
                        MediaSourceRow(source: source)
                    }
                }
            }
            .themedRows()
        }
    }
}

/// An installed media source in a list.
struct MediaSourceRow: View {
    let source: MediaHub.SourceSummary

    var body: some View {
        HStack(spacing: 12) {
            MediaSourceIcon(url: source.iconURL, name: source.name)
            VStack(alignment: .leading, spacing: 2) {
                Text(source.name)
                Text([Locale.current.localizedString(forLanguageCode: source.lang) ?? source.lang, "v\(source.version)"]
                    .joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if !source.isVerified {
                UnverifiedBadge()
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A source's icon, or its initial on a tinted square.
struct MediaSourceIcon: View {
    let url: URL?
    let name: String

    @State private var image: UIImage?

    var body: some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(.pink.gradient)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Text(String(name.prefix(1))).font(.headline).foregroundStyle(.white)
                }
            }
            .frame(width: 32, height: 32)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .task(id: url) { image = await MediaImages.load(url?.absoluteString) }
            .accessibilityHidden(true)
    }
}

/// Anime › Sources › Add-ons: the installed Stremio add-ons that take anime ids, each with "Use for anime"
/// (`docs/stremio-anime.md`). Left out when none does.
struct AnimeAddonsSection: View {
    let manage: () -> Void

    @Environment(AppModel.self) private var app

    var body: some View {
        let hub = app.media.stremio
        if !hub.animeAddons.isEmpty {
            Section {
                ForEach(hub.animeAddons) { addon in
                    HStack(spacing: 12) {
                        StremioAddonLogo(url: addon.manifest.logo, size: 32)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(addon.name)
                            Text(line(addon))
                                .font(.caption)
                                .foregroundStyle(addon.ref.needsSetup ? .orange : .secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Toggle("Use for anime", isOn: Binding(
                            get: { hub.usesForAnime(addon.manifest) },
                            set: { hub.setUsesForAnime(addon.manifest, $0) }
                        ))
                        .labelsHidden()
                        .disabled(!addon.ref.isUsable)
                    }
                    .accessibilityElement(children: .combine)
                }
                Button(action: manage) {
                    Label("Manage add-ons", systemImage: "puzzlepiece.extension")
                }
            } header: {
                Text("Add-ons")
            } footer: {
                Text("Streams from these add-ons are listed next to the anime sources in Where to watch.")
            }
            .themedRows()
        }
    }

    private func line(_ addon: InstalledStremioAddon) -> String {
        if addon.ref.needsSetup {
            return "Needs setting up again"
        }
        if !addon.ref.enabled {
            return "Off in Add-ons"
        }
        return AnimeStremio.support(addon.manifest) == .kitsu ? "Kitsu ids" : "IMDb ids only"
    }
}

/// Browse › Sources in Movies & TV: the installed add-ons (what each serves, "Off" when disabled) opening the
/// add-on page, then Manage add-ons.
struct StremioSourcesList: View {
    let manage: () -> Void

    @Environment(AppModel.self) private var app

    var body: some View {
        let hub = app.media.stremio
        List {
            Section {
                ForEach(hub.addons) { addon in
                    NavigationLink(value: Route.stremioAddon(key: addon.key)) {
                        HStack(spacing: 12) {
                            StremioAddonLogo(url: addon.manifest.logo, size: 32)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(addon.name)
                                Text(addon.ref.needsSetup ? "Needs setting up again"
                                    : addon.ref.enabled ? addon.servesLine : "Off")
                                    .font(.caption)
                                    .foregroundStyle(addon.ref.needsSetup ? .orange : .secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
            }
            .themedRows()
            Section {
                Button(action: manage) {
                    Label("Manage add-ons", systemImage: "puzzlepiece.extension")
                }
            }
            .themedRows()
        }
        .listStyle(.insetGrouped)
        .task { await hub.start() }
        .refreshable { await hub.refreshManifests() }
    }
}
