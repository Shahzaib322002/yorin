import MangaData
import MediaCore
import SwiftUI

/// Categories for the selected titles, with three-state checks: a dash for a category only some have (left alone
/// unless tapped). "New category" and "Edit categories" below. Changes apply when the sheet closes.
struct MediaCategoriesSheet: View {
    let items: [MediaLibraryItem]
    let apply: ([Int64: MediaCategoryCheck]) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    @State private var categories: [MediaCategoryRecord] = []
    @State private var checks: [Int64: MediaCategoryCheck] = [:]
    @State private var changed = false
    @State private var creating = false
    @State private var newName = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(categories) { category in
                        row(category)
                    }
                }
                Section {
                    Button {
                        newName = ""
                        creating = true
                    } label: {
                        Label("New category", systemImage: "plus")
                    }
                    NavigationLink {
                        MediaCategoriesEditor()
                    } label: {
                        Label("Edit categories", systemImage: "pencil")
                    }
                }
            }
            .themedBackground()
            .navigationTitle(items.count == 1 ? items[0].title : "\(items.count) selected")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .alert("New category", isPresented: $creating) {
                TextField("Name", text: $newName)
                Button("Cancel", role: .cancel) {}
                Button("Create", action: create)
            }
            .task { await reload() }
            .onDisappear {
                if changed {
                    apply(checks)
                }
            }
        }
    }

    private func row(_ category: MediaCategoryRecord) -> some View {
        let id = category.id ?? -1
        let check = checks[id] ?? .off
        return Button {
            Haptics.play(.selection)
            checks[id] = check.tapped
            changed = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol(check))
                    .font(.title3)
                    .foregroundStyle(check == .off ? AnyShapeStyle(.tertiary) : AnyShapeStyle(palette.primary))
                    .contentTransition(.symbolEffect(.replace))
                Text(category.name).foregroundStyle(Color.primary)
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(check == .on ? "Checked" : check == .mixed ? "Some titles" : "Not checked")
    }

    private func symbol(_ check: MediaCategoryCheck) -> String {
        switch check {
        case .on: "checkmark.square.fill"
        case .off: "square"
        case .mixed: "minus.square.fill"
        }
    }

    private func reload() async {
        categories = await (try? app.database.mediaCategories()) ?? []
        let fresh = MediaCategorySelection.checks(categories: categories.compactMap(\.id), items: items)
        for (id, check) in fresh where checks[id] == nil {
            checks[id] = check
        }
    }

    /// A new category starts checked; a name in use (ignoring case) is refused.
    private func create() {
        guard let name = MediaCategoryNames.validated(newName, existing: categories) else {
            Haptics.play(.failure)
            return
        }
        Task {
            if let id = try? await app.database.createMediaCategory(named: name).id {
                checks[id] = .on
                changed = true
            }
            MediaModeStore.shared.libraryChanged()
            await reload()
        }
    }
}

/// The tune button's sheet, in the manga library sheet's style: Sort and Display for this mode. Anime and Movies & TV
/// keep their own settings; manga is not touched.
struct MediaLibraryDisplaySheet: View {
    var mode: MediaMode = .anime

    private enum Tab: String, CaseIterable, Identifiable {
        case sort = "Sort", display = "Display"

        var id: Self {
            self
        }
    }

    @Environment(\.dismiss) private var dismiss
    @State private var tab: Tab = Self.initialTab
    @AppStorage(AnimeSeasonGrouping.key) private var groupSeasons = false
    private let display: MediaLibraryDisplayPrefs

    private static var initialTab: Tab {
        #if DEBUG
            // `-uitest-media-display-tab` opens on Display, for screenshots.
            if ProcessInfo.processInfo.arguments.contains("-uitest-media-display-tab") {
                return .display
            }
        #endif
        return .sort
    }

    init(mode: MediaMode = .anime) {
        self.mode = mode
        display = MediaLibraryDisplayPrefs(mode: mode)
    }

    var body: some View {
        NavigationStack {
            Form {
                Picker("Tab", selection: $tab) {
                    ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)

                switch tab {
                case .sort:
                    sortSections
                case .display:
                    displaySections
                }
            }
            .navigationTitle(mode.title)
            .navigationBarTitleDisplayMode(.inline)
            .themedBackground()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                        .accessibilityIdentifier("media.display.done")
                }
            }
        }
    }

    // MARK: Sort

    @ViewBuilder
    private var sortSections: some View {
        Section("Sort by") {
            ForEach(MediaLibrarySort.allCases) { option in
                checkRow(option.label, selected: display.sort == option) { display.sort = option }
            }
        }
        .themedRows()
        Section {
            Toggle("Reverse order", isOn: display.$reversed)
            Toggle("Continue watching row", isOn: display.$continueWatching)
        }
        .themedRows()
    }

    // MARK: Display

    @ViewBuilder
    private var displaySections: some View {
        Section("Layout") {
            ForEach(MediaLibraryLayout.allCases) { layout in
                checkRow(layout.title, selected: display.layout == layout) { display.layout = layout }
            }
            if display.layout.isGrid {
                VStack(alignment: .leading, spacing: 6) {
                    LabeledContent("Items per row", value: "\(itemsPerRow)")
                    Slider(value: display.$gridSize, in: MediaLibraryDisplaySettings.gridSizeRange, step: 0.1) {
                        Text("Items per row")
                    }
                    .accessibilityValue("\(itemsPerRow)")
                }
            }
        }
        .themedRows()
        Section("Badges") {
            Toggle("Unwatched episodes", isOn: display.$unwatchedBadge)
            Toggle("Downloaded episodes", isOn: display.$downloadedBadge)
            Toggle("Language", isOn: display.$languageBadge)
        }
        .themedRows()
        Section {
            Picker("Category layout", selection: Binding(
                get: { display.categoryLayout },
                set: { display.categoryLayout = $0 }
            )) {
                ForEach(MediaLibraryCategoryLayout.allCases) { Text($0.title).tag($0) }
            }
            Toggle("Show number of items", isOn: display.$counts)
            if mode == .anime {
                Toggle(isOn: $groupSeasons) {
                    Text("Group anime seasons")
                    Text("One entry per show, seasons inside")
                }
                .onChange(of: groupSeasons) { MediaModeStore.shared.libraryChanged() }
            }
            NavigationLink {
                MediaCategoriesEditor()
            } label: {
                Text("Edit categories").foregroundStyle(Color.accentColor)
            }
        } header: {
            Text("Categories")
        } footer: {
            Text("\(mode.title) keeps its own display settings. Manga is not changed.")
        }
        .themedRows()
    }

    private var itemsPerRow: Int {
        let width = UIScreen.current?.bounds.width ?? 390
        return MediaLibraryDisplaySettings.itemsPerRow(
            gridSize: display.gridSize,
            width: width - 32,
            coverScale: Double(AdaptiveLayout.coverScale)
        )
    }

    private func checkRow(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.play(.selection)
            action()
        } label: {
            HStack {
                Text(title).foregroundStyle(Color.primary)
                Spacer()
                if selected {
                    Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Color.accentColor)
                }
            }
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Create, rename, reorder and delete media categories. Deleting a category leaves its titles in their others.
struct MediaCategoriesEditor: View {
    @Environment(AppModel.self) private var app
    @State private var categories: [MediaCategoryRecord] = []
    @State private var creating = false
    @State private var renaming: MediaCategoryRecord?
    @State private var name = ""
    @State private var refused = false

    var body: some View {
        List {
            ForEach(categories) { category in
                Button {
                    name = category.name
                    renaming = category
                } label: {
                    Label(category.name, systemImage: "folder").foregroundStyle(Color.primary)
                }
                .tint(.primary)
                .accessibilityHint("Renames the category")
            }
            .onMove(perform: move)
            .onDelete(perform: delete)
        }
        .environment(\.editMode, .constant(.active))
        .themedBackground()
        .navigationTitle("Edit categories")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("New category", systemImage: "plus") {
                    name = ""
                    creating = true
                }
            }
        }
        .overlay {
            if categories.isEmpty {
                ContentUnavailableView("No categories", systemImage: "folder", description: Text("Tap + to add one."))
            }
        }
        .alert("New category", isPresented: $creating) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Create") { save(nil) }
        }
        .alert("Rename category", isPresented: Binding { renaming != nil } set: {
            if !$0 {
                renaming = nil
            }
        }) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Rename") { save(renaming) }
        }
        .alert("That name is taken", isPresented: $refused) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Another category already has this name.")
        }
        .task { await reload() }
    }

    private func reload() async {
        categories = await (try? app.database.mediaCategories()) ?? []
    }

    private func save(_ category: MediaCategoryRecord?) {
        guard let valid = MediaCategoryNames.validated(name, existing: categories, excluding: category?.id) else {
            if !name.trimmingCharacters(in: .whitespaces).isEmpty {
                refused = true
            }
            return
        }
        Task {
            if let id = category?.id {
                try? await app.database.renameMediaCategory(id: id, to: valid)
            } else {
                _ = try? await app.database.createMediaCategory(named: valid)
            }
            await changed()
        }
    }

    private func move(from source: IndexSet, to destination: Int) {
        categories.move(fromOffsets: source, toOffset: destination)
        let ids = categories.compactMap(\.id)
        Task {
            try? await app.database.reorderMediaCategories(ids)
            await changed()
        }
    }

    private func delete(_ offsets: IndexSet) {
        let ids = offsets.compactMap { categories[$0].id }
        categories.remove(atOffsets: offsets)
        Task {
            for id in ids {
                try? await app.database.deleteMediaCategory(id: id)
            }
            await changed()
        }
    }

    private func changed() async {
        Haptics.play(.success)
        MediaModeStore.shared.libraryChanged()
        await reload()
    }
}
