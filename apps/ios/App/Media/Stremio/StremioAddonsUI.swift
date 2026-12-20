import MediaCore
import SourceRuntime
import SwiftUI

/// An add-on's 36 pt logo tile (corner 9), or the hub glyph without a logo.
struct StremioAddonLogo: View {
    let url: String?
    var size: CGFloat = 36

    @State private var image: UIImage?

    var body: some View {
        RoundedRectangle(cornerRadius: size / 4, style: .continuous)
            .fill(.purple.gradient)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFit().padding(size * 0.1)
                } else {
                    Image(systemName: "puzzlepiece.extension.fill")
                        .font(.system(size: size * 0.45, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size / 4, style: .continuous))
            .task(id: url) { image = await MediaImages.load(url) }
            .accessibilityHidden(true)
    }
}

/// Extensions & Add-ons › Add-ons, as list sections: a full-width tinted Add add-on button, then the installed
/// add-ons (drag to reorder, a switch each, a health dot), with the order's footer. The Add sheet is presented by
/// the page that owns the List (`adding`): a `.sheet` attached to a List section is torn down when the list
/// redraws, which closed the sheet the moment it opened.
struct StremioAddonsSections: View {
    @Environment(AppModel.self) private var app
    @Binding var adding: Bool

    var body: some View {
        let hub = app.media.stremio
        Section {
            Button {
                adding = true
            } label: {
                Label("Add add-on", systemImage: "plus")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentColor)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        }
        Section {
            ForEach(hub.addons) { addon in
                NavigationLink {
                    StremioAddonPage(key: addon.key)
                } label: {
                    StremioAddonRow(addon: addon)
                }
            }
            .onMove { source, destination in
                var ordered = hub.addons
                ordered.move(fromOffsets: source, toOffset: destination)
                Task { await hub.reorder(ordered) }
            }
        } header: {
            Text("Installed")
        } footer: {
            Text("Streams are listed in this order. Drag to change it.")
        }
        .themedRows()
        .task { await hub.start() }
    }
}

/// An installed add-on: logo, name with a health dot, what it serves (or "Needs setting up again" in orange), switch.
private struct StremioAddonRow: View {
    let addon: InstalledStremioAddon

    @Environment(AppModel.self) private var app

    var body: some View {
        let hub = app.media.stremio
        HStack(spacing: 12) {
            StremioAddonLogo(url: app.yorinServer.iconURL(forAddon: addon.key) ?? addon.manifest.logo)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(addon.name).lineLimit(1)
                    if let dot = hub.health(addon).dot, dot != .green {
                        Circle().fill(dot == .red ? Color.red : .orange).frame(width: 7, height: 7)
                            .accessibilityLabel(dot.accessibilityLabel)
                    }
                }
                Text(addon.ref.needsSetup ? "Needs setting up again" : addon.servesLine)
                    .font(.caption)
                    .foregroundStyle(addon.ref.needsSetup ? .orange : .secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if app.yorinServer.owner(ofAddon: addon.key) == nil {
                Toggle("Enabled", isOn: Binding {
                    addon.ref.enabled
                } set: { enabled in
                    Task { await hub.setEnabled(addon, enabled) }
                })
                .labelsHidden()
            }
        }
        .frame(minHeight: 44)
    }
}

/// The Add sheet: a hint, a rounded field (Paste when empty, Preview when filled; Go previews), the preview card and
/// Install (or Update add-on when one with the same id is installed).
struct StremioAddAddonSheet: View {
    var initialLink = ""

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var link = ""
    @State private var preview: StremioAddonPreview?
    @State private var loading = false
    @State private var error: String?
    @State private var installing = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Paste an add-on's link. It usually ends in manifest.json; stremio:// links work too.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    field
                    if let error {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                    if loading {
                        ProgressView().frame(maxWidth: .infinity).padding(.top, 20)
                    }
                    if let preview {
                        StremioPreviewCard(preview: preview)
                        installButton(preview)
                    }
                }
                .padding(20)
            }
            .themedBackground()
            .navigationTitle("Add add-on")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .formSheetSizing()
        .onAppear {
            if link.isEmpty {
                link = initialLink
            }
        }
    }

    private var field: some View {
        HStack(spacing: 8) {
            TextField("https://…/manifest.json", text: $link)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .submitLabel(.go)
                .onSubmit { Task { await load() } }
            Button(link.isEmpty ? "Paste" : "Preview") {
                if link.isEmpty {
                    link = UIPasteboard.general.string ?? ""
                }
                Task { await load() }
            }
            .font(.subheadline.weight(.semibold))
        }
        .padding(.horizontal, 14)
        .frame(height: 48)
        .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func installButton(_ preview: StremioAddonPreview) -> some View {
        let replacing = app.media.stremio.replaced(by: preview) != nil
        return Button {
            installing = true
            Task {
                do {
                    try await app.media.stremio.install(preview)
                    Haptics.play(.success)
                    dismiss()
                } catch {
                    self.error = error.localizedDescription
                    Haptics.play(.failure)
                }
                installing = false
            }
        } label: {
            Text(replacing ? "Update add-on" : "Install")
                .font(.headline)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .background(Capsule().fill(Color.accentColor))
        }
        .buttonStyle(.plain)
        .disabled(installing)
    }

    private func load() async {
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        loading = true
        error = nil
        preview = nil
        defer { loading = false }
        do {
            preview = try await app.media.stremio.preview(text)
        } catch let failure as StremioError where failure == .notAnAddon {
            error = "That link doesn't lead to a Stremio add-on."
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// The preview card: 48 logo, name, `v1.2.0 · host`, description (4 lines), capsules for types (grey) and resources
/// (tinted), an orange line when configuration is required.
private struct StremioPreviewCard: View {
    let preview: StremioAddonPreview

    var body: some View {
        let manifest = preview.manifest
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                StremioAddonLogo(url: manifest.logo, size: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(manifest.name).font(.headline)
                    Text("v\(manifest.version) · \(StremioSecrets.host(preview.url))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if let description = manifest.description, !description.isEmpty {
                Text(description).font(.subheadline).foregroundStyle(.secondary).lineLimit(4)
            }
            ChipFlow(spacing: 6, maxRows: 3) {
                ForEach(manifest.types, id: \.self) { type in
                    capsule(TVDiscoverModel.typeName(type), tinted: false)
                }
                ForEach(manifest.resourceNames, id: \.self) { resource in
                    capsule(resource.capitalized, tinted: true)
                }
            }
            if manifest.configurationRequired {
                Label("This add-on needs setting up on its site first", systemImage: "gearshape.fill")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func capsule(_ title: String, tinted: Bool) -> some View {
        Text(title)
            .font(.caption.weight(.medium))
            .foregroundStyle(tinted ? Color.accentColor : .secondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(tinted ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.07), in: Capsule())
    }
}

/// The add-on page: centred logo, name, version and host, Built in, description; Enabled, Configure and Paste a new
/// link for configurable add-ons; "Show on Discover" per catalog; Types, Provides, Health; Remove add-on.
struct StremioAddonPage: View {
    let key: String

    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @State private var relinking = false
    @State private var confirmingRemoval = false
    private var discover = TVDiscoverPreferences.shared

    init(key: String) {
        self.key = key
    }

    private var addon: InstalledStremioAddon? {
        app.media.stremio.addons.first { $0.key == key }
    }

    var body: some View {
        Group {
            if let addon {
                content(addon)
            } else {
                ContentUnavailableView("Add-on removed", systemImage: "puzzlepiece.extension")
            }
        }
        .themedBackground()
        .navigationTitle(addon?.name ?? "Add-on")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func content(_ addon: InstalledStremioAddon) -> some View {
        let hub = app.media.stremio
        let manifest = addon.manifest
        let owner = app.yorinServer.owner(ofAddon: addon.key)
        return List {
            Section {
                intro(addon)
            }
            if LocalAniyomiAddons.isLocal(addon.ref.manifestURL) {
                Section {
                    Text("An Aniyomi extension on this iPhone. Turn it off or remove it in Settings › Extensions.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .themedRows()
                discoverSection(manifest)
                about(addon)
            } else {
                if let owner {
                    Section {
                        Label(
                            owner.isPaused
                                ? "Paused: \(owner.name) isn't answering"
                                : "Runs on \(owner.name)",
                            systemImage: "server.rack"
                        )
                        .foregroundStyle(owner.isPaused ? Color.orange : Color.primary)
                    } footer: {
                        Text("This add-on is managed by the Yorin server. Remove the server to remove it.")
                    }
                    .themedRows()
                }
                if owner == nil {
                    Section {
                        Toggle("Enabled", isOn: Binding { addon.ref.enabled } set: { enabled in
                            Task { await hub.setEnabled(addon, enabled) }
                        })
                        if manifest.configurable {
                            Button("Configure") {
                                if let url = URL(string: StremioRoutes
                                    .configureURL(manifestURL: addon.ref.manifestURL)) {
                                    openURL(url)
                                }
                            }
                            .disabled(addon.ref.needsSetup)
                            Button("Paste a new link") { relinking = true }
                        }
                    }
                    .themedRows()
                }
                discoverSection(manifest)
                about(addon)
                if owner == nil {
                    Section {
                        Button("Remove add-on", role: .destructive) { confirmingRemoval = true }
                    }
                    .themedRows()
                }
            }
        }
        .listStyle(.insetGrouped)
        .sheet(isPresented: $relinking) {
            StremioAddAddonSheet()
        }
        .confirmationDialog(
            "Remove \(manifest.name)?",
            isPresented: $confirmingRemoval,
            titleVisibility: .visible
        ) {
            Button("Remove add-on", role: .destructive) {
                Task {
                    await hub.remove(addon)
                    dismiss()
                }
            }
        } message: {
            Text("Titles in your library stay.")
        }
    }

    /// Centred logo, name, version and host, "Built in", the description.
    private func intro(_ addon: InstalledStremioAddon) -> some View {
        let manifest = addon.manifest
        return VStack(spacing: 8) {
            StremioAddonLogo(url: app.yorinServer.iconURL(forAddon: addon.key) ?? manifest.logo, size: 72)
            Text(manifest.name).font(.title3.weight(.bold))
            Text("v\(manifest.version) · \(StremioSecrets.host(addon.ref.manifestURL))")
                .font(.footnote)
                .foregroundStyle(.secondary)
            if addon.isBuiltIn {
                Text("Built in")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(.primary.opacity(0.08), in: Capsule())
            }
            if let description = manifest.description, !description.isEmpty {
                Text(description)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            if addon.ref.needsSetup {
                Text("Needs setting up again")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.orange)
            }
        }
        .frame(maxWidth: .infinity)
        .listRowBackground(Color.clear)
    }

    /// A "Show on Discover" switch per discoverable catalog, writing Discover's hidden rows.
    @ViewBuilder
    private func discoverSection(_ manifest: StremioManifest) -> some View {
        let catalogs = manifest.catalogs.compactMap { catalog in
            TvDiscoverRows.rowId(manifestID: manifest.id, catalog: catalog).map { (catalog, $0) }
        }
        if !catalogs.isEmpty {
            Section("Show on Discover") {
                ForEach(catalogs, id: \.1) { catalog, rowID in
                    Toggle(isOn: Binding { !discover.hidden.contains(rowID) } set: { _ in discover.toggle(rowID) }) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(catalog.name)
                            Text(TVDiscoverModel.typeName(catalog.type)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .themedRows()
        }
    }

    private func about(_ addon: InstalledStremioAddon) -> some View {
        Section("About") {
            LabeledContent("Types", value: addon.manifest.types.map(TVDiscoverModel.typeName).joined(separator: ", "))
            LabeledContent("Provides", value: addon.servesLine)
            LabeledContent("Health", value: healthText(addon))
        }
        .themedRows()
    }

    /// "Working", "Not used yet", "Some requests failed", "Not responding" (+ the last error).
    private func healthText(_ addon: InstalledStremioAddon) -> String {
        let status = app.media.stremio.health(addon)
        let summary = SourceHealthLogic.errorSummary(
            SourceHealthMonitor.shared.records[StremioHub.healthID(addon.manifest.id)]
        )
        let base = switch status {
        case .unknown: "Not used yet"
        case .healthy: "Working"
        case .degraded, .needsCloudflare: "Some requests failed"
        case .failing, .dead: "Not responding"
        }
        guard status != .healthy, status != .unknown, let summary else { return base }
        return "\(base) · \(summary)"
    }
}
