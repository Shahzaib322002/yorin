// swiftlint:disable file_length type_body_length function_body_length line_length cyclomatic_complexity
import MangaCore
import SourceRuntime
import SwiftUI

/// One source's sheet: its health and the fix, Browse, Update and Share link, Pinned and Show in Browse, the main
/// settings and "All N settings", where it comes from, and Remove source.
struct SourceSheet: View {
    let item: SourceListItem
    /// The newer version in its repo, when there is one.
    let update: AvailableItem?
    let libraryTitles: Int
    let removed: () -> Void

    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.dismiss) private var dismiss
    @Environment(\.navigate) private var navigate
    @Environment(\.openURL) private var openURL
    @Environment(\.palette) private var palette
    @State private var confirmingRemoval = false
    @State private var novelSettings = false
    private var queue = SourceInstallQueue.shared

    init(item: SourceListItem, update: AvailableItem?, libraryTitles: Int, removed: @escaping () -> Void) {
        self.item = item
        self.update = update
        self.libraryTitles = libraryTitles
        self.removed = removed
    }

    private var sourceID: Int64? {
        item.sourceIDs.first
    }

    /// The live health line: it changes after a retry or an update.
    private var health: SourceHealthLine {
        item.health
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    if health.tone == .bad || health.tone == .warn {
                        healthCard
                    }
                    actions
                    if sourceID != nil {
                        browseSection
                    }
                    settingsSection
                    aboutSection
                    Button("Remove source", role: .destructive) { confirmingRemoval = true }
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .sourcesCard()
                        .padding(.horizontal, 16)
                        .padding(.top, 22)
                }
                .padding(.bottom, 24)
            }
            .themedBackground()
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
        .sheet(isPresented: $novelSettings) {
            if let id = sourceID {
                NovelPluginSettingsSheet(sourceID: id, update: nil, onRemoved: { dismiss() }, onChange: {})
            }
        }
        .confirmationDialog("Remove “\(item.name)”?", isPresented: $confirmingRemoval, titleVisibility: .visible) {
            Button("Remove source", role: .destructive) {
                removed()
                dismiss()
            }
        } message: {
            Text(libraryTitles > 0
                ? "\(libraryTitles) title\(libraryTitles == 1 ? "" : "s") in your library use it. They stay in your library."
                : "You can add it again later.")
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 14) {
            SourceIcon(name: item.name, url: item.iconURL, size: 56)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name).font(.title2.weight(.bold))
                Text([item.badge.capitalized, item.detail, item.version].compactMap(\.self).filter { !$0.isEmpty }
                    .joined(separator: " · "))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }

    private var healthCard: some View {
        HStack(spacing: 12) {
            Image(systemName: health.tone == .bad ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                .font(.title3)
                .foregroundStyle(health.tone.dot)
            VStack(alignment: .leading, spacing: 2) {
                Text(headline).font(.subheadline.weight(.semibold))
                // An empty Text still takes a line: a one-part message left a blank row under it.
                if !detailLine.isEmpty {
                    Text(detailLine).font(.footnote).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            if let action = health.action, action != .update {
                Button(action.title) { perform(action) }
                    .buttonStyle(.plain)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(palette.onPrimary)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 34)
                    .background(palette.primary, in: Capsule())
            }
        }
        .padding(14)
        .background(health.tone.dot.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.top, 16)
    }

    private var headline: String {
        health.text.components(separatedBy: " · ").first ?? health.text
    }

    private var detailLine: String {
        let parts = health.text.components(separatedBy: " · ")
        return parts.count > 1 ? parts.dropFirst().joined(separator: " · ") : ""
    }

    private func perform(_ action: SourceHealthLine.Action) {
        switch action {
        case .openSite:
            if let id = sourceID, let url = siteURL(id) {
                navigate(.webView(url)); dismiss()
            }
        case .retry:
            if let id = sourceID {
                Task { await SourceHealthMonitor.shared.check(app: app, sourceID: id) }
            }
        case .signIn, .addLink, .update:
            browse()
        }
    }

    private func siteURL(_ id: Int64) -> URL? {
        if case .novel = item.target {
            return app.novels.effectiveSite(sourceID: id).flatMap(URL.init(string:))
        }
        return app.source(id: id).flatMap { URL(string: "\($0.baseURL)/") }
    }

    // MARK: Actions

    private var actions: some View {
        HStack(spacing: 10) {
            Button { browse() } label: { Text("Browse") }
                .buttonStyle(SourcesPrimaryButtonStyle())
                .disabled(sourceID == nil)
            Button {
                if let update {
                    queue.enqueue([update], app: app)
                }
            } label: {
                Text(updateTitle)
            }
            .buttonStyle(SourcesSecondaryButtonStyle())
            .disabled(update == nil || queue.state(update?.id ?? "").isActive)
            if let url = shareURL {
                ShareLink(item: url) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.body.weight(.semibold))
                        .frame(width: 50, height: 46)
                        .background(Color.primary.opacity(0.08), in: Capsule())
                }
                .accessibilityLabel("Share link")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
    }

    private var updateTitle: String {
        guard let update else { return "Update" }
        switch queue.state(update.id) {
        case .working, .downloading, .queued: return "Updating…"
        case .done: return "Updated"
        default: return "Update"
        }
    }

    private var shareURL: URL? {
        item.repository.flatMap(URL.init(string:))
    }

    private func browse() {
        guard let id = sourceID else { return }
        dismiss()
        switch item.target {
        case .media: navigate(.mediaSource(id: id))
        case .novel: navigate(.novelSource(id: id))
        case .local where item.tabs.contains(.anime): navigate(.mediaSource(id: id))
        default: navigate(.source(id: id, listing: .popular))
        }
    }

    // MARK: Sections

    private var browseSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SourcesSectionLabel("IN BROWSE")
            VStack(spacing: 0) {
                Toggle("Pinned", isOn: Binding {
                    item.sourceIDs.allSatisfy { preferences.pinnedSources.contains(String($0)) }
                } set: { on in
                    for id in item.sourceIDs where preferences.pinnedSources.contains(String(id)) != on {
                        preferences.togglePinned(id)
                    }
                })
                .padding(.horizontal, 14)
                .frame(minHeight: 50)
                Divider().padding(.leading, 14)
                Toggle("Show in Browse and search", isOn: Binding {
                    !item.sourceIDs.allSatisfy { preferences.hiddenSources.contains(String($0)) }
                } set: { shown in
                    for id in item.sourceIDs {
                        if shown {
                            preferences.hiddenSources.remove(String(id))
                        } else {
                            preferences.hiddenSources.insert(String(id))
                        }
                    }
                })
                .padding(.horizontal, 14)
                .frame(minHeight: 50)
            }
            .tint(palette.primary)
            .sourcesCard()
            .padding(.horizontal, 16)
        }
    }

    @ViewBuilder
    private var settingsSection: some View {
        if let id = sourceID {
            switch item.target {
            case .manga, .local:
                if let local = app.source(id: id) as? LocalExtensionSource, local.info.configurable == true {
                    VStack(alignment: .leading, spacing: 0) {
                        SourcesSectionLabel("SOURCE SETTINGS")
                        NavigationLink { SourceSettingsView(sourceID: id) } label: { linkRow("Settings") }
                            .buttonStyle(.plain)
                            .sourcesCard()
                            .padding(.horizontal, 16)
                    }
                } else if let source = app.source(id: id), !source.preferenceDefinitions.isEmpty {
                    let definitions = source.preferenceDefinitions
                    // The first two switches or pickers, drawn straight in the card like Pinned above; text fields and
                    // multi-selects need the full page. (A Form per row nested a grouped list in the card and clipped
                    // it.)
                    let preview = Array(definitions.filter(\.fitsInlineRow).prefix(2))
                    VStack(alignment: .leading, spacing: 0) {
                        SourcesSectionLabel("SOURCE SETTINGS")
                        VStack(spacing: 0) {
                            // The link only when the card leaves something out: "All 1 setting" under that one setting
                            // says nothing.
                            let showsAll = preview.count == definitions.count
                            ForEach(Array(preview.enumerated()), id: \.offset) { index, definition in
                                if index > 0 {
                                    Divider().padding(.leading, 14)
                                }
                                PreferenceRow(definition: definition, store: source.preferences, inline: true)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 6)
                                    .frame(minHeight: 50)
                            }
                            if !showsAll {
                                if !preview.isEmpty {
                                    Divider().padding(.leading, 14)
                                }
                                NavigationLink {
                                    SourceSettingsView(sourceID: id)
                                } label: {
                                    // Nothing previewed (only text fields or multi-selects): just "Settings".
                                    linkRow(preview.isEmpty ? "Settings" : "All \(definitions.count) settings")
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .tint(palette.primary)
                        .sourcesCard()
                        .padding(.horizontal, 16)
                    }
                }
            case .media:
                if app.media.source(id: id)?.hasSettings == true {
                    VStack(alignment: .leading, spacing: 0) {
                        SourcesSectionLabel("SOURCE SETTINGS")
                        NavigationLink { MediaSourceSettingsView(sourceID: id) } label: { linkRow("Settings") }
                            .buttonStyle(.plain)
                            .sourcesCard()
                            .padding(.horizontal, 16)
                    }
                }
            case .novel:
                VStack(alignment: .leading, spacing: 0) {
                    SourcesSectionLabel("SOURCE SETTINGS")
                    Button { novelSettings = true } label: { linkRow("Settings") }
                        .buttonStyle(.plain)
                        .sourcesCard()
                        .padding(.horizontal, 16)
                }
            default:
                EmptyView()
            }
        }
    }

    private func linkRow(_ title: String) -> some View {
        HStack {
            Text(title).font(.body)
            Spacer()
            Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 50)
        .contentShape(Rectangle())
    }

    private var aboutSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SourcesSectionLabel("ABOUT")
            VStack(alignment: .leading, spacing: 6) {
                if let repository = item.repository, let url = URL(string: repository) {
                    Text("From \(AppModel.repositoryLabel(url))")
                } else {
                    Text("Installed from a file")
                }
                if libraryTitles > 0 {
                    Text("Used by \(libraryTitles) title\(libraryTitles == 1 ? "" : "s") in your library")
                } else {
                    Text("No titles in your library use it")
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 20)
        }
    }
}
