import MangaData
import SwiftUI

/// J2K's library sheet: Filter, Sort, Display and Categories.
struct LibraryOptionsSheet: View {
    let categories: [CategoryRecord]
    /// Called when the library sort changes, so it applies to every category again.
    let sortChanged: () -> Void

    enum Tab: String, CaseIterable, Identifiable {
        case filter = "Filter", sort = "Sort", display = "Display", categories = "Categories"

        var id: Self {
            self
        }
    }

    @Environment(AppPreferences.self) private var preferences
    @State private var tab: Tab = .filter

    var body: some View {
        @Bindable var preferences = preferences
        @Bindable var insights = LibraryInsightsSettings.shared
        NavigationStack {
            Form {
                Picker("Tab", selection: $tab) {
                    ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)

                switch tab {
                case .filter:
                    filterSection
                case .sort:
                    Section {
                        ForEach(LibrarySort.allCases.filter { $0 != .dragAndDrop }) { sort in
                            Button {
                                if preferences.librarySort == sort {
                                    preferences.librarySortAscending.toggle()
                                } else {
                                    preferences.librarySort = sort
                                }
                                sortChanged()
                            } label: {
                                HStack {
                                    Label(sort.title, systemImage: sort.systemImage).foregroundStyle(.primary)
                                    Spacer()
                                    if preferences.librarySort == sort {
                                        Image(systemName: preferences.librarySortAscending ? "arrow.up" : "arrow.down")
                                    }
                                }
                            }
                        }
                    } footer: {
                        Text("Sorts every category. Each category header can also pick its own sort.")
                    }
                    .themedRows()
                case .display:
                    Section {
                        Picker("Layout", selection: $preferences.libraryLayout) {
                            ForEach(LibraryLayout.allCases) { Text($0.title).tag($0) }
                        }
                        if preferences.libraryLayout != .list {
                            VStack(alignment: .leading) {
                                Text("Grid size")
                                Slider(value: $preferences.gridSize, in: 0.6 ... 2, step: 0.1) {
                                    Text("Grid size")
                                } minimumValueLabel: {
                                    Image(systemName: "square.grid.3x3").font(.caption)
                                } maximumValueLabel: {
                                    Image(systemName: "square.grid.2x2").font(.caption)
                                }
                            }
                        }
                        Picker("Unread badge", selection: $preferences.unreadBadge) {
                            ForEach(UnreadBadge.allCases) { Text($0.title).tag($0) }
                        }
                        Toggle("Download badge", isOn: $preferences.downloadBadge)
                        Toggle("Tracker status badge", isOn: $insights.statusBadges)
                        NavigationLink {
                            LibrarySectionsView()
                        } label: {
                            LabeledContent("Library sections", value: LibrarySectionsView.summary)
                        }
                    }
                    .themedRows()
                    Section("Categories") {
                        Picker("Category layout", selection: $preferences.categoryLayout) {
                            ForEach(LibraryCategoryLayout.allCases) { Text($0.title).tag($0) }
                        }
                        Toggle("Show number of items", isOn: $preferences.categoryItemCounts)
                        Picker("Category header", selection: $preferences.categoryHeaderBehaviour) {
                            ForEach(LibraryCategoryHeaderBehaviour.allCases) { Text($0.title).tag($0) }
                        }
                    }
                    .themedRows()
                case .categories:
                    CategoriesEditor(categories: categories)
                }
            }
            .navigationTitle("Library")
            .navigationBarTitleDisplayMode(.inline)
            .themedBackground()
        }
    }

    @ViewBuilder
    private var filterSection: some View {
        @Bindable var preferences = preferences
        Section {
            Picker("Unread", selection: $preferences.filterUnread) {
                Text("Off").tag(0)
                Text("Unread").tag(1)
                Text("Read").tag(2)
                Text("Not started").tag(3)
                Text("In progress").tag(4)
            }
            triFilter(
                "Downloaded",
                $preferences.filterDownloaded,
                include: "Downloaded",
                exclude: "Not downloaded"
            )
            triFilter("Completed", $preferences.filterCompleted, include: "Completed", exclude: "Ongoing")
            Picker("Series type", selection: $preferences.filterMangaType) {
                Text("Off").tag(0)
                ForEach(LibraryLogic.SeriesType.allCases.filter { $0 != .webtoon }, id: \.rawValue) {
                    Text($0.title).tag($0.rawValue)
                }
            }
            triFilter(
                "Bookmarked",
                $preferences.filterBookmarked,
                include: "Bookmarked",
                exclude: "Not bookmarked"
            )
            triFilter("Tracked", $preferences.filterTracked, include: "Tracked", exclude: "Not tracked")
            if preferences.libraryFilters().activeCount > 0 {
                Button("Clear filters", role: .destructive) { preferences.clearLibraryFilters() }
            }
        }
        .themedRows()
    }

    private func triFilter(_ title: String, _ value: Binding<Int>, include: String, exclude: String) -> some View {
        Picker(title, selection: value) {
            Text("Off").tag(0)
            Text(include).tag(1)
            Text(exclude).tag(2)
        }
    }
}

/// Create, rename, reorder and delete categories (J2K's category controller).
struct CategoriesEditor: View {
    let categories: [CategoryRecord]

    @Environment(AppModel.self) private var app
    @State private var newName = ""
    @State private var renaming: CategoryRecord?
    @State private var renameText = ""

    /// Adds a "Show in library" switch to each category and a row for Default (Settings › Library › Categories).
    var showsVisibility = false

    var body: some View {
        Section {
            if showsVisibility {
                visibilityRow(Label("Default", systemImage: "tray.fill"), id: CategoryRecord.defaultID)
                    .moveDisabled(true)
            } else if categories.isEmpty {
                Label("No categories yet", systemImage: "folder")
                    .foregroundStyle(.secondary)
            }
            ForEach(categories) { category in
                visibilityRow(Label(category.name, systemImage: "folder.fill"), id: category.id)
                    .swipeActions {
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            Task { try? await app.database.deleteCategory(id: category.id ?? -1) }
                        }
                        Button("Rename", systemImage: "pencil") {
                            renaming = category
                            renameText = category.name
                        }
                        .tint(.orange)
                    }
                    .contextMenu {
                        Button("Rename", systemImage: "pencil") {
                            renaming = category
                            renameText = category.name
                        }
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            Task { try? await app.database.deleteCategory(id: category.id ?? -1) }
                        }
                    }
            }
            .onMove { from, to in
                var ids = categories.compactMap(\.id)
                ids.move(fromOffsets: from, toOffset: to)
                Task { try? await app.database.reorderCategories(ids) }
            }
            HStack {
                TextField("New category", text: $newName)
                    .onSubmit(add)
                Button(action: add) {
                    Image(systemName: "plus.circle.fill").font(.title3)
                }
                .buttonStyle(.borderless)
                .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityLabel("Add category")
            }
        } header: {
            Text("Categories")
        } footer: {
            Text(showsVisibility
                ? "Swipe to rename or delete. Hold and drag to reorder. Switched-off categories don't show in the "
                + "library on this device; their series stay in them."
                : "Swipe to rename or delete. Hold and drag to reorder.")
        }
        .themedRows()
        .alert("Rename category", isPresented: Binding(get: { renaming != nil }, set: {
            if !$0 {
                renaming = nil
            }
        })) {
            TextField("Name", text: $renameText)
            Button("Cancel", role: .cancel) {}
            Button("Rename") {
                if let category = renaming, let id = category.id, !renameText.isEmpty {
                    LibraryUpdateSettings.shared.renameCategory(from: category.name, to: renameText)
                    Task { try? await app.database.renameCategory(id: id, to: renameText) }
                }
            }
        }
    }

    @ViewBuilder
    private func visibilityRow(_ label: some View, id: Int64?) -> some View {
        if showsVisibility, let id {
            let store = SmartCategoryStore.shared
            HStack {
                label.foregroundStyle(store.hiddenCategoryIDs.contains(id) ? Color.secondary : Color.primary)
                Spacer(minLength: 8)
                Toggle("Show in library", isOn: Binding(
                    get: { !store.hiddenCategoryIDs.contains(id) },
                    set: { store.setCategoryHidden(!$0, id: id) }
                ))
                .labelsHidden()
            }
        } else {
            label
        }
    }

    private func add() {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !categories.contains(where: { $0.name == name }) else { return }
        Task { try? await app.database.createCategory(named: name) }
        newName = ""
    }
}
