// swiftlint:disable file_length type_body_length line_length multiple_closures_with_trailing_closure
import NovelRuntime
import SwiftUI

/// One source's settings, as the approved design: a header with Browse and Update, Covers, Site access (a check, the
/// site in a web view, cookies), the plugin's own settings from `describe().pluginSettings`, then Show in Browse and
/// Uninstall. A change is saved at once (text on submit or when the field loses focus); `onChange` runs after the
/// sheet closes.
struct NovelPluginSettingsSheet: View {
    let sourceID: Int64
    /// The repository's newer version of this plugin, if there is one.
    var update: NovelRepoEntry?
    var onRemoved: () -> Void = {}
    let onChange: () -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.navigate) private var navigate
    @State private var definitions: [NovelSettingDefinition] = []
    @State private var values: [String: NovelJSON] = [:]
    @State private var changed = false
    @State private var browserHosts: [String] = []
    @State private var browserOn: Set<String> = []
    @State private var webPage: WebPage?
    @State private var confirmingUninstall = false
    @State private var confirmingCookies = false
    @State private var updating = false
    @State private var cookiesCleared = false
    @FocusState private var focused: String?
    private var covers = NovelCatalogCovers.shared
    private var sourceState = NovelSourceState.shared

    init(
        sourceID: Int64,
        update: NovelRepoEntry? = nil,
        onRemoved: @escaping () -> Void = {},
        onChange: @escaping () -> Void
    ) {
        self.sourceID = sourceID
        self.update = update
        self.onRemoved = onRemoved
        self.onChange = onChange
    }

    private var store: NovelPluginSettingsStore? {
        app.novels.settingsStore(sourceID: sourceID)
    }

    private var plugin: InstalledNovelPlugin? {
        app.novels.source(id: sourceID)
    }

    private var site: String? {
        app.novels.effectiveSite(sourceID: sourceID)
    }

    var body: some View {
        NavigationStack {
            List {
                headerSection
                coversSection
                siteSection
                if !definitions.isEmpty {
                    pluginSection
                }
                Section {
                    Toggle("Show in Browse", isOn: Binding {
                        sourceState.isShownInBrowse(sourceID)
                    } set: { sourceState.setShownInBrowse($0, sourceID: sourceID) })
                        .frame(minHeight: 44)
                    Button("Uninstall", role: .destructive) { confirmingUninstall = true }
                        .frame(minHeight: 44)
                }
                .listRowBackground(rowColor)
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .themedBackground()
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { finish() }
                        .fontWeight(.semibold)
                }
            }
            .onChange(of: focused) { old, _ in
                if let old {
                    commitText(old)
                }
            }
        }
        .task { await load() }
        .onDisappear {
            if changed {
                changed = false
                onChange()
            }
        }
        .webViewSheet(page: $webPage) {}
        .confirmationDialog(
            "Uninstall \(plugin?.name ?? "this source")?",
            isPresented: $confirmingUninstall,
            titleVisibility: .visible
        ) {
            Button("Uninstall", role: .destructive) { uninstall() }
        } message: {
            Text("Novels already in your library stay, and read again once the plugin is back.")
        }
        .confirmationDialog(
            "Clear cookies for this site?",
            isPresented: $confirmingCookies,
            titleVisibility: .visible
        ) {
            Button("Clear cookies", role: .destructive) {
                Task {
                    await NovelSourceState.clearCookies(forSite: site ?? "")
                    sourceState.record(check: nil, sourceID: sourceID)
                    cookiesCleared = true
                }
            }
        } message: {
            Text("You may be asked to pass the site's check again.")
        }
        .presentationDetents([.large])
    }

    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    private var rowColor: Color {
        palette.card(dark: colorScheme == .dark)
    }

    // MARK: Header

    private var headerSection: some View {
        Section {
            VStack(spacing: 8) {
                NovelSourceIcon(name: plugin?.name ?? "?", url: plugin?.iconURL.flatMap(URL.init(string:)), size: 72)
                Text(plugin?.name ?? app.novels.sourceName(id: sourceID))
                    .font(.title2.weight(.bold))
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                Text(headerMeta)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                HStack(spacing: 8) {
                    Button {
                        dismiss()
                        navigate(.novelSource(id: sourceID))
                    } label: {
                        Text("Browse")
                            .font(.subheadline.weight(.bold))
                            .padding(.horizontal, 18)
                            .frame(minHeight: 44)
                            .background(Color.novelsAccent, in: Capsule())
                            .foregroundStyle(Color.novelsOnAccent)
                    }
                    .buttonStyle(.plain)
                    .disabled(app.novels.isBroken(sourceID))
                    if let update {
                        Button {
                            updating = true
                            Task {
                                _ = try? await app.novels.manager.install(update)
                                await app.novels.refresh()
                                updating = false
                                changed = true
                                onRemoved()
                            }
                        } label: {
                            Group {
                                if updating {
                                    ProgressView()
                                } else {
                                    Text("Update to \(update.version)")
                                }
                            }
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 18)
                            .frame(minHeight: 44)
                            .background(Color.primary.opacity(0.1), in: Capsule())
                            .foregroundStyle(.primary)
                        }
                        .buttonStyle(.plain)
                        .disabled(updating)
                    }
                }
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity)
            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 8, trailing: 16))
            .listRowBackground(Color.clear)
        }
    }

    private var headerMeta: String {
        guard let plugin else { return "" }
        var parts: [String] = []
        if let bookFiles = app.novels.offersBookFiles(sourceID: sourceID) {
            parts.append(bookFiles ? "Book files" : "Web novels")
        }
        parts.append(plugin.lang.lowercased() == "multi" ? "Multi-language" : SourceSections.languageName(plugin.lang))
        parts.append("v\(plugin.version)")
        if let url = URL(string: plugin.repository) {
            parts.append(AppModel.repositoryLabel(url))
        }
        return parts.joined(separator: " \u{B7} ")
    }

    // MARK: Covers, site access

    private var coversSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Picker("Covers", selection: Binding {
                    covers.isCatalogFirst(sourceID)
                } set: { covers.setCatalogFirst($0, sourceID: sourceID) }) {
                    Text("Source first").tag(false)
                    Text("Catalog first").tag(true)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("novel-covers-picker")
                Text(covers.isCatalogFirst(sourceID)
                    ? "Look each novel up in Open Library, Google Books or AniList and show that cover when it finds a good match, else the site's. Kept on this device only."
                    :
                    "Use the site's covers, and fall back to Open Library, Google Books or AniList when one is missing or slow.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        } header: {
            Text("Covers")
        }
        .listRowBackground(rowColor)
    }

    private var siteSection: some View {
        Section {
            let check = sourceState.needsCheck(sourceID)
            HStack(spacing: 12) {
                Circle()
                    .fill(check == nil ? Color.green : Color(hex: 0xE8B34B))
                    .frame(width: 9, height: 9)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(check == nil ? "No check needed" : "Needs a check").font(.subheadline.weight(.medium))
                    Text(check == nil
                        ? "The site loaded normally last time"
                        : "The site asked to confirm you're human")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if let check {
                    NovelCapsuleButton(title: "Open", busy: false) { webPage = WebPage(url: check) }
                }
            }
            .frame(minHeight: 44)
            .accessibilityElement(children: .combine)
            if let site, let url = URL(string: site) {
                Button {
                    webPage = WebPage(url: url)
                } label: {
                    HStack {
                        Text("Open site in WebView")
                        Spacer()
                        Image(systemName: "arrow.up.right").font(.footnote).foregroundStyle(.secondary)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .foregroundStyle(.primary)
                Button {
                    confirmingCookies = true
                } label: {
                    HStack {
                        Text(cookiesCleared ? "Cookies cleared" : "Clear cookies for this site")
                        Spacer()
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .foregroundStyle(.primary)
            }
            ForEach(browserHosts, id: \.self) { host in
                Toggle("Load \(host) through browser", isOn: Binding {
                    browserOn.contains(host)
                } set: { setBrowser($0, host: host) })
                    .frame(minHeight: 44)
            }
        } header: {
            Text("Site access")
        } footer: {
            if !browserHosts.isEmpty {
                Text(
                    "Load through browser is for sites whose check only works in a browser: requests run inside a hidden "
                        + "web view. Turn it off to load directly again."
                )
            }
        }
        .listRowBackground(rowColor)
    }

    private var pluginSection: some View {
        Section {
            ForEach(definitions) { definition in
                row(definition)
            }
            Button("Reset to defaults", role: .destructive, action: reset)
                .frame(minHeight: 44)
        } header: {
            Text("Plugin settings")
        } footer: {
            Text("These come from the plugin. The source reloads after you change one.")
        }
        .listRowBackground(rowColor)
    }

    private func uninstall() {
        guard let plugin else { return }
        Task {
            try? await app.novels.manager.uninstall(plugin)
            await app.novels.refresh()
            onRemoved()
            dismiss()
        }
    }

    @ViewBuilder
    private func row(_ definition: NovelSettingDefinition) -> some View {
        switch definition.kind {
        case .text:
            LabeledContent(definition.label) {
                TextField(definition.label, text: textBinding(definition))
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focused, equals: definition.key)
                    .onSubmit { commitText(definition.key) }
            }
            .frame(minHeight: 44)
        case .toggle:
            Toggle(definition.label, isOn: Binding {
                if case let .bool(value)? = values[definition.key] {
                    value
                } else {
                    false
                }
            } set: { set(.bool($0), for: definition.key) })
                .frame(minHeight: 44)
        case .select:
            Picker(definition.label, selection: Binding {
                values[definition.key]?.string ?? ""
            } set: { set(.string($0), for: definition.key) }) {
                ForEach(definition.options, id: \.value) { Text($0.label).tag($0.value) }
            }
            .frame(minHeight: 44)
        case .checkboxGroup:
            VStack(alignment: .leading, spacing: 0) {
                Text(definition.label).font(.subheadline).foregroundStyle(.secondary).padding(.top, 8)
                ForEach(definition.options, id: \.value) { option in
                    Button {
                        toggle(option.value, in: definition)
                    } label: {
                        HStack {
                            Text(option.label).foregroundStyle(.primary)
                            Spacer()
                            if selected(definition).contains(option.value) {
                                Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                            }
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected(definition).contains(option.value) ? .isSelected : [])
                }
            }
        }
    }

    // MARK: Values

    private func setBrowser(_ on: Bool, host: String) {
        NovelBrowserHosts.shared.setOn(on, host: host)
        if on {
            browserOn.insert(host)
        } else {
            browserOn.remove(host)
        }
    }

    private func load() async {
        definitions = await app.novels.settingDefinitions(sourceID: sourceID)
        browserHosts = app.novels.browserHosts(sourceID: sourceID)
        browserOn = Set(browserHosts.filter { NovelBrowserHosts.shared.isOn($0) })
        guard let store else { return }
        for definition in definitions {
            values[definition.key] = store.value(for: definition)
        }
    }

    private func textBinding(_ definition: NovelSettingDefinition) -> Binding<String> {
        Binding {
            values[definition.key]?.string ?? ""
        } set: { values[definition.key] = .string($0) }
    }

    private func selected(_ definition: NovelSettingDefinition) -> [String] {
        if case let .array(list)? = values[definition.key] {
            return list.compactMap(\.string)
        }
        return []
    }

    private func toggle(_ option: String, in definition: NovelSettingDefinition) {
        var current = selected(definition)
        if let index = current.firstIndex(of: option) {
            current.remove(at: index)
        } else {
            current.append(option)
        }
        set(.array(current.map(NovelJSON.string)), for: definition.key)
    }

    private func set(_ value: NovelJSON, for key: String) {
        values[key] = value
        store?.save(value, for: key)
        changed = true
    }

    private func commitText(_ key: String) {
        guard let definition = definitions.first(where: { $0.key == key }), definition.kind == .text,
              let value = values[key], let store, value != store.value(for: definition) else { return }
        set(value, for: key)
    }

    private func reset() {
        store?.reset(definitions)
        for definition in definitions {
            values[definition.key] = definition.defaultValue
        }
        changed = true
    }

    private func finish() {
        for definition in definitions where definition.kind == .text {
            commitText(definition.key)
        }
        dismiss()
    }
}

private struct SourceSettingsTarget: Identifiable {
    let id: Int64
}

extension View {
    /// Presents a source's settings; the source reloads when a setting changed.
    func novelSettingsSheet(
        _ sourceID: Binding<Int64?>,
        update: @escaping (Int64) -> NovelRepoEntry? = { _ in nil },
        onRemoved: @escaping () -> Void = {}
    ) -> some View {
        modifier(NovelSettingsSheetModifier(sourceID: sourceID, update: update, onRemoved: onRemoved))
    }
}

private struct NovelSettingsSheetModifier: ViewModifier {
    @Binding var sourceID: Int64?
    let update: (Int64) -> NovelRepoEntry?
    let onRemoved: () -> Void
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        content.sheet(item: target) { target in
            NovelPluginSettingsSheet(sourceID: target.id, update: update(target.id), onRemoved: onRemoved) {
                Task { await app.novels.reloadPlugin(sourceID: target.id) }
            }
        }
    }

    private var target: Binding<SourceSettingsTarget?> {
        Binding {
            sourceID.map(SourceSettingsTarget.init)
        } set: { sourceID = $0?.id }
    }
}
