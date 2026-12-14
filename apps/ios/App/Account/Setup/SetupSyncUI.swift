import SwiftUI
import YorinAccount

/// Settings › Account › Sources and extensions (the switch) and "Set up from your account" (the row that opens the
/// sheet), after the Sync card (`docs/design/setup-sync/setup-Account.dc.html`).
struct SetupSyncSection: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette

    var body: some View {
        @Bindable var setup = app.setup
        Section {
            Toggle(isOn: $setup.enabled) {
                SettingsLabel(
                    "Sources and extensions",
                    subtitle: "Repos, extensions, plugins, add-ons, servers and source settings. "
                        + "Sign-ins and keys stay on each device.",
                    systemImage: "puzzlepiece.extension.fill",
                    color: .teal
                )
            }
            .accessibilityIdentifier("setup-sync-toggle")
            .onChange(of: setup.enabled) { _, on in
                if on {
                    Task { await app.account.syncNow(app: app) }
                }
            }
            if setup.enabled {
                Button { setup.isSheetOpen = true } label: {
                    HStack {
                        SettingsLabel(
                            "Set up from your account",
                            subtitle: setup.status.hasAny ? setup.status.subtitle : "Nothing from your account yet",
                            systemImage: "arrow.triangle.2.circlepath",
                            color: .orange
                        )
                        Spacer()
                        if setup.status.needsYou > 0 {
                            Text("\(setup.status.needsYou)")
                                .font(.footnote.weight(.bold).monospacedDigit())
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(palette.primary.opacity(0.18)))
                                .foregroundStyle(palette.readableAccent(on: palette.background))
                        }
                        Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.tertiary)
                    }
                    .foregroundStyle(.primary)
                }
                .accessibilityIdentifier("setup-sync-open")
            }
        } header: {
            Text("Sources and extensions")
        } footer: {
            Text("What this device can't run stays in your account for your other devices.")
        }
        .themedRows()
        .task { await setup.refresh() }
    }
}

extension View {
    /// The "Set up from your account" sheet, and the slot the Sources page's "From your account" row reads.
    func setupSync() -> some View {
        modifier(SetupSyncModifier())
    }
}

private struct SetupSyncModifier: ViewModifier {
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        @Bindable var setup = app.setup
        content
            .environment(\.sourcesAccountSetup, SetupSyncSourcesSlot.make(app))
            .sheet(isPresented: $setup.isSheetOpen) {
                // Presented from above `.themedRoot()` at the app root, so the sheet takes the theme itself.
                SetupSheetView()
                    .themedRoot()
            }
            .task { await app.setup.refresh() }
    }
}

/// The sheet, after `setup-Sheet.dc.html`: Needs you (an action opens the right screen), Failed (Retry), Not on this
/// device (folded once seen) and Set up (folded).
struct SetupSheetView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette

    var body: some View {
        RoutedStack {
            SetupSheetContent()
                .navigationTitle("Set up from your account")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") { dismiss() }
                    }
                }
        }
        .environment(app)
        .presentationDragIndicator(.visible)
    }
}

private struct SetupSheetContent: View {
    @Environment(AppModel.self) private var app
    @Environment(\.navigate) private var navigate
    @Environment(\.palette) private var palette
    @State private var showsUnavailable = false
    @State private var showsDone = false
    @State private var showsSkipped = false
    @State private var serverForm: ServerSignIn?

    /// The add-server form a "Needs you" server row opens, filled from the setup row (never secrets).
    private enum ServerSignIn: Identifiable {
        case media(MediaServerAddSheet.Prefill)
        case book(address: String, name: String, user: String, preset: String)

        var id: String {
            switch self {
            case let .media(prefill): prefill.id.uuidString
            case let .book(address, name, user, preset): "book|\(address)|\(name)|\(user)|\(preset)"
            }
        }
    }

    private var overview: SetupOverview {
        app.setup.overview
    }

    var body: some View {
        List {
            summary
            if !overview.needsYou.isEmpty {
                Section("Needs you") {
                    ForEach(overview.needsYou) { item in
                        row(item, systemImage: nil, tint: palette.primary, skippable: true) {
                            Button(item.action) { open(item) }
                                .buttonStyle(.borderedProminent)
                                .buttonBorderShape(.capsule)
                                .controlSize(.small)
                                .accessibilityIdentifier("setup-action-\(item.key)")
                        }
                    }
                }
            }
            if !overview.failed.isEmpty {
                Section("Failed") {
                    ForEach(overview.failed) { item in
                        row(item, systemImage: "exclamationmark.circle", tint: .red, skippable: true) {
                            Button("Retry") { Task { await app.setup.retry(item.key, app: app) } }
                                .buttonStyle(.bordered)
                                .buttonBorderShape(.capsule)
                                .controlSize(.small)
                                .accessibilityIdentifier("setup-retry-\(item.key)")
                        }
                    }
                }
            }
            if !overview.unavailable.isEmpty {
                Section {
                    DisclosureGroup(isExpanded: $showsUnavailable) {
                        ForEach(overview.unavailable) { item in
                            row(item, systemImage: "iphone.slash", tint: .secondary, skippable: true) { EmptyView() }
                        }
                    } label: {
                        group("Not on this device", detail: overview.unavailableLine, count: overview.unavailable.count)
                    }
                    if !overview.done.isEmpty {
                        DisclosureGroup(isExpanded: $showsDone) {
                            ForEach(overview.done) { item in
                                row(item, systemImage: "checkmark.circle", tint: .green) { EmptyView() }
                            }
                        } label: {
                            group("Set up", detail: overview.doneLine, count: overview.done.count)
                        }
                    }
                } footer: {
                    Text("Items this device can't run stay in your account, so your other devices keep them.")
                }
            } else if !overview.done.isEmpty {
                Section {
                    DisclosureGroup(isExpanded: $showsDone) {
                        ForEach(overview.done) { item in
                            row(item, systemImage: "checkmark.circle", tint: .green) { EmptyView() }
                        }
                    } label: {
                        group("Set up", detail: overview.doneLine, count: overview.done.count)
                    }
                }
            }
            if !overview.skipped.isEmpty {
                Section {
                    DisclosureGroup(isExpanded: $showsSkipped) {
                        ForEach(overview.skipped) { item in
                            row(item, systemImage: "slash.circle", tint: .secondary) {
                                Button("Set up here") { Task { await app.setup.unskip(item.key, app: app) } }
                                    .buttonStyle(.bordered)
                                    .buttonBorderShape(.capsule)
                                    .controlSize(.small)
                                    .accessibilityIdentifier("setup-unskip-\(item.key)")
                            }
                        }
                    } label: {
                        group("Skipped", detail: "Not set up on this device", count: overview.skipped.count)
                    }
                } footer: {
                    Text("Only on this device. Your other devices still set these up.")
                }
            }
            if overview.isEmpty {
                Section {
                    Text("Nothing from your account yet. Repos, extensions, plugins, add-ons and servers you set up on "
                        + "your other devices show here once they sync.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .themedBackground()
        .task {
            // The first time, what this device can't run is shown open; after that it is a quiet count.
            showsUnavailable = overview.newUnavailable > 0
            await app.setup.reevaluate(app: app)
        }
        .onDisappear { Task { await app.setup.noticedUnavailable() } }
        .sheet(item: $serverForm, onDismiss: {
            Task { await app.setup.reevaluate(app: app) }
        }) { form in
            switch form {
            case let .media(prefill): MediaServerAddSheet(prefill: prefill).environment(app).themedRoot()
            case let .book(address, name, user, preset):
                BookServerSheet(
                    initialAddress: address,
                    initialPreset: BookServer.Preset(rawValue: preset) ?? .other,
                    initialName: name,
                    initialUser: user
                )
                .environment(app)
                .themedRoot()
            }
        }
    }

    private var summary: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(overview.ready) of \(overview.total) ready").font(.headline)
                    if let last = app.setup.status.lastChange {
                        Text("set up \(last.formatted(.relative(presentation: .named)))")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                ProgressView(value: Double(overview.ready), total: Double(max(overview.total, 1)))
                    .tint(palette.primary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("setup-summary")
        }
    }

    private func group(_ title: String, detail: String, count: Int) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if !detail.isEmpty {
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Text("\(count)").foregroundStyle(.secondary).monospacedDigit()
        }
    }

    @ViewBuilder
    private func row(
        _ item: SetupOverview.Item,
        systemImage: String?,
        tint: Color,
        skippable: Bool = false,
        @ViewBuilder trailing: () -> some View
    ) -> some View {
        let content = rowContent(item, systemImage: systemImage, tint: tint, trailing: trailing)
        if skippable {
            content
                .swipeActions(edge: .trailing) {
                    Button("Don't set up here") { Task { await app.setup.skip(item.key) } }
                        .tint(.gray)
                }
                .contextMenu {
                    Button("Don't set up here", systemImage: "slash.circle") {
                        Task { await app.setup.skip(item.key) }
                    }
                }
        } else {
            content
        }
    }

    private func rowContent(
        _ item: SetupOverview.Item,
        systemImage: String?,
        tint: Color,
        @ViewBuilder trailing: () -> some View
    ) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(tint.opacity(0.16))
                if let systemImage {
                    Image(systemName: systemImage).foregroundStyle(tint)
                } else {
                    Text(item.monogram).font(.subheadline.weight(.heavy)).foregroundStyle(tint)
                }
            }
            .frame(width: 38, height: 38)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(item.why).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 8)
            trailing()
        }
        .accessibilityElement(children: .contain)
    }

    /// The screen where the user finishes it: its sign-in, or the add-on's private link.
    private func open(_ item: SetupOverview.Item) {
        if let form = Self.serverForm(for: item) {
            serverForm = form
            return
        }
        guard let route = Self.route(for: item.key) else { return }
        navigate(route)
    }

    /// A server row's sign-in is the add-server form for its kind, filled from the row.
    private static func serverForm(for item: SetupOverview.Item) -> ServerSignIn? {
        guard case let .key(.server(server, keyURL, keyUser)) = SetupKey.parse(item.key) else { return nil }
        let address = item.fields["url"].flatMap { $0.isEmpty ? nil : $0 } ?? keyURL
        let user = item.fields["user"].flatMap { $0.isEmpty ? nil : $0 } ?? keyUser
        let name = item.fields["name"] ?? ""
        func media(_ kind: MediaServerAddSheet.Kind) -> ServerSignIn {
            .media(.init(kind: kind, address: address, username: user, name: name))
        }
        switch server {
        case "jellyfin", "emby": return media(.jellyfin)
        case "suwayomi": return media(.suwayomi)
        case "webdav": return media(.webdav)
        case "smb": return media(.smb)
        case "opds": return .book(
                address: address,
                name: name,
                user: user,
                preset: SetupSkips.opdsPreset(fields: item.fields, keyURL: keyURL)
            )
        default: return nil
        }
    }

    static func route(for key: String) -> Route? {
        guard case let .key(parsed) = SetupKey.parse(key) else { return nil }
        switch parsed {
        case .addon: return .mediaSourcesSection(.addons)
        case let .server(server, _, _):
            switch server {
            case "jellyfin": return .mediaSourcesSection(.servers)
            case "opds": return .extensions(.novels)
            default: return .mangaSources
            }
        default: return nil
        }
    }
}
