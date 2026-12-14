import SwiftUI

/// Settings › Appearance › Title pages: pick a kind of page, see it live, and change its layout.
struct TitlePagesSettingsView: View {
    @State private var kind = TitlePageKind.manga

    var body: some View {
        VStack(spacing: 0) {
            Picker("Page", selection: $kind) {
                ForEach(TitlePageKind.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding([.horizontal, .top], 16)
            TitlePageEditor(kind: kind).id(kind)
        }
        .navigationTitle("Title pages")
        .navigationBarTitleDisplayMode(.inline)
        .themedBackground()
    }
}

/// "Customize page…": the editor in a sheet over the page, which follows every change.
struct TitlePageEditorSheet: View {
    let kind: TitlePageKind
    /// The open title, so the preview shows it rather than a made-up one.
    var content: TitlePreviewContent?

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            TitlePageEditor(kind: kind, content: content)
                .navigationTitle("Customize page")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
        }
    }
}

/// A live preview of the header on top and the layout's settings under it. One editor for the sheet and the settings.
struct TitlePageEditor: View {
    let kind: TitlePageKind
    var content: TitlePreviewContent?

    private let stored: TitleLayout
    @State private var reordering = false
    @State private var confirmingReset = false

    init(kind: TitlePageKind, content: TitlePreviewContent? = nil) {
        self.kind = kind
        self.content = content
        stored = TitleLayout(kind)
    }

    private var layout: Binding<TitlePageLayout> {
        Binding { stored.value } set: { stored.value = $0 }
    }

    var body: some View {
        let layout = layout
        VStack(spacing: 0) {
            TitlePagePreview(kind: kind, layout: layout.wrappedValue, content: content)
                .padding(16)
            Form {
                barSection(layout)
                buttonsSection(layout)
                Section("Top right") {
                    Toggle(isOn: layout.topShare) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Share button")
                            Text("Next to \u{22EF}, as one glass capsule").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .themedRows()
                menuSection(layout)
                Section("Title") {
                    Toggle(isOn: layout.showOtherTitle) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Show other title")
                            Text("The original or English title under the name, when there is one")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .themedRows()
                Section {
                    Toggle("Same for every type", isOn: Binding {
                        stored.sameForEveryType
                    } set: { stored.sameForEveryType = $0 })
                    Button("Reset to default", role: .destructive) { confirmingReset = true }
                } footer: {
                    Text("Each type keeps its own layout; Same for every type uses this one everywhere.")
                }
                .themedRows()
            }
            .environment(\.editMode, .constant(reordering ? .active : .inactive))
            .scrollContentBackground(.hidden)
        }
        .confirmationDialog(
            "Reset this layout to its default?",
            isPresented: $confirmingReset,
            titleVisibility: .visible
        ) {
            Button("Reset to default", role: .destructive) { stored.reset() }
        }
    }

    private func barSection(_ layout: Binding<TitlePageLayout>) -> some View {
        Section("Button bar") {
            Picker("Style", selection: layout.barStyle) {
                ForEach(TitleBarStyle.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            Picker("Icons", selection: layout.iconColor) {
                ForEach(TitleIconColor.allCases) { Text($0.title).tag($0) }
            }
        }
        .themedRows()
    }

    private func buttonsSection(_ layout: Binding<TitlePageLayout>) -> some View {
        let max = layout.wrappedValue.barStyle.maxButtons
        let offered = TitleAction.available(for: kind)
        let addable = offered.filter { !layout.wrappedValue.barButtons.contains($0) }
        // Only the buttons this kind of page has; ones left from another kind stay saved but out of the list.
        let shown = layout.wrappedValue.barButtons.filter(offered.contains)
        return Section {
            ForEach(shown) { action in
                Label(action.title, systemImage: action.systemImage)
            }
            .onMove { source, destination in
                var moved = shown
                moved.move(fromOffsets: source, toOffset: destination)
                layout.wrappedValue.barButtons = TitlePageLayout.merged(
                    layout.wrappedValue.barButtons,
                    shown: shown,
                    reordered: moved
                )
            }
            .onDelete { offsets in
                let removed = offsets.map { shown[$0] }
                layout.wrappedValue.barButtons.removeAll { removed.contains($0) }
            }
            if !addable.isEmpty {
                Menu {
                    ForEach(addable) { action in
                        Button(action.title, systemImage: action.systemImage) {
                            layout.wrappedValue.barButtons.append(action)
                        }
                    }
                } label: {
                    Label("Add a button", systemImage: "plus")
                }
            }
        } header: {
            HStack {
                Text("In the bar")
                Spacer()
                Button(reordering ? "Done" : "Reorder") { reordering.toggle() }
                    .font(.subheadline)
                    .textCase(nil)
            }
        } footer: {
            Text("Up to 3 in Connected with the label beside the icon (4 or 5 put it under), \(max) in the "
                + "\(layout.wrappedValue.barStyle.title) style here. Swipe a button to remove it.")
        }
        .themedRows()
    }

    private func menuSection(_ layout: Binding<TitlePageLayout>) -> some View {
        let value = layout.wrappedValue
        let inBar = value.shownButtons(available: Set(TitleAction.available(for: kind)))
        let count = value.menuItems(defaults: TitleMenuItem.items(for: kind).map(\.id), inBar: inBar).count
        return Section("\u{22EF} Menu") {
            NavigationLink {
                TitleMenuOrderView(kind: kind, layout: layout)
            } label: {
                LabeledContent("Choose and order", value: "\(count) items")
            }
        }
        .themedRows()
    }
}

/// Which entries the ⋯ menu shows and in what order; "Customize page…" stays last whatever is chosen.
struct TitleMenuOrderView: View {
    let kind: TitlePageKind
    @Binding var layout: TitlePageLayout

    var body: some View {
        let items = TitleMenuItem.items(for: kind)
        let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        let all = layout.arranged(items.map(\.id))
        // Actions are pinned at the top of the menu while they're not in the bar, so they aren't listed here.
        let order = all.filter { !TitlePageLayout.isAction($0) }
        List {
            Section {
                ForEach(order, id: \.self) { id in
                    if let item = byID[id] {
                        Toggle(isOn: Binding {
                            !layout.menuHidden.contains(id)
                        } set: { shown in
                            layout.menuHidden.removeAll { $0 == id }
                            if !shown {
                                layout.menuHidden.append(id)
                            }
                        }) {
                            Label(item.title, systemImage: item.systemImage)
                        }
                    }
                }
                .onMove { source, destination in
                    var moved = order
                    moved.move(fromOffsets: source, toOffset: destination)
                    layout.menuOrder = TitlePageLayout.merged(all, shown: order, reordered: moved)
                }
            } footer: {
                Text("Actions that aren't in the bar (or at the top right) always show first, and can't be hidden. "
                    + "Customize page\u{2026} is always the last entry.")
            }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle("\u{22EF} Menu")
        .navigationBarTitleDisplayMode(.inline)
        .themedBackground()
    }
}

/// What the preview shows of the open title: its cover, name, other name and the lines under it.
struct TitlePreviewContent {
    let title: String
    /// The other name (original or English), shown when the layout says so and it differs.
    var otherTitle: String?
    /// The lines under the name, as the page shows them: an SF Symbol and its text.
    var details: [(icon: String, text: String)] = []
    /// Whether it is in the library, for the Library button's state.
    var inLibrary = false
    let cover: AnyView
}

/// The top of a title page drawn with the layout being edited, as the page shows it: the back button and the
/// Share / ⋯ capsule, the cover with the name, other name and detail lines, and the button bar. The open title when
/// there is one (Customize page), else made-up content (Settings).
struct TitlePagePreview: View {
    let kind: TitlePageKind
    let layout: TitlePageLayout
    var content: TitlePreviewContent?

    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let card = palette.card(dark: colorScheme == .dark)
        let tint = layout.iconColor == .white ? Color.primary : palette.readableAccent(on: card)
        VStack(alignment: .leading, spacing: 12) {
            topBar(tint: tint)
            HStack(alignment: .top, spacing: 12) {
                cover
                    .frame(width: 72, height: 108)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .shadow(color: .black.opacity(0.2), radius: 5, y: 3)
                VStack(alignment: .leading, spacing: 4) {
                    Text(content?.title ?? "Moonlit Archive").font(.headline).lineLimit(2)
                    if let other = otherTitle {
                        Text(other).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                    }
                    ForEach(Array(details.enumerated()), id: \.offset) { _, line in
                        Label(line.text, systemImage: line.icon)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            TitleActionBar(layout: layout, available: Set(TitleAction.available(for: kind))) { action in
                let inLibrary = action == .library && (content?.inLibrary ?? true)
                return AnyView(ActionLabel(title: inLibrary ? "In library" : action.title, filled: inLibrary) {
                    Image(systemName: inLibrary ? "heart.fill" : action.systemImage).font(.title3)
                })
            }
        }
        .allowsHitTesting(false)
        .padding(12)
        .background(card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview of a title page")
    }

    /// The back button on the left, Share (when it sits up here) and ⋯ in one capsule on the right.
    private func topBar(tint: Color) -> some View {
        HStack {
            Image(systemName: "chevron.left")
                .font(.body.weight(.semibold))
                .frame(width: 34, height: 34)
                .background(.thinMaterial, in: Circle())
            Spacer()
            HStack(spacing: 0) {
                if layout.topShare {
                    Image(systemName: "square.and.arrow.up").frame(width: 38, height: 34)
                }
                Image(systemName: "ellipsis").frame(width: 38, height: 34)
            }
            .font(.body.weight(.semibold))
            .padding(.horizontal, 2)
            .background(.thinMaterial, in: Capsule())
        }
        .foregroundStyle(tint)
    }

    @ViewBuilder
    private var cover: some View {
        if let content {
            content.cover
        } else {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(LinearGradient(
                    colors: [palette.primary, palette.primary.opacity(0.4)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ))
        }
    }

    private var details: [(icon: String, text: String)] {
        content?.details ?? [("person", "Rin Aoki"), ("clock", "Ongoing"), ("safari", "Example Source")]
    }

    /// The other name under the title, as the page shows it.
    private var otherTitle: String? {
        guard let content else {
            return layout.showOtherTitle ? "\u{6708}\u{5149}\u{306E}\u{30A2}\u{30FC}\u{30AB}\u{30A4}\u{30D6}" : nil
        }
        return TitlePageLayout.otherTitle(
            shown: content.title,
            other: content.otherTitle,
            enabled: layout.showOtherTitle
        )
    }
}
