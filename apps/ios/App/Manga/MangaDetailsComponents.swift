import MangaData
import SwiftUI

/// Picks categories for a manga, as J2K's `SetCategoriesSheet`, with "New category" to create
/// one on the spot (it starts checked).
struct CategoryPicker: View {
    @State private var categories: [CategoryRecord]
    @State private var selected: Set<Int64>
    let confirmTitle: String
    let confirm: (Set<Int64>) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var creating = false
    @State private var newName = ""

    init(
        categories: [CategoryRecord],
        selected: Set<Int64>,
        confirmTitle: String,
        confirm: @escaping (Set<Int64>) -> Void
    ) {
        _categories = State(initialValue: categories)
        _selected = State(initialValue: selected)
        self.confirmTitle = confirmTitle
        self.confirm = confirm
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(categories) { category in
                    row(category)
                }
                Button {
                    newName = ""
                    creating = true
                } label: {
                    Label("New category", systemImage: "plus")
                }
            }
            .navigationTitle("Categories")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(confirmTitle) {
                        confirm(selected)
                        dismiss()
                    }
                }
            }
            .alert("New category", isPresented: $creating) {
                TextField("Name", text: $newName)
                Button("Cancel", role: .cancel) {}
                Button("Create") { create() }
            }
        }
    }

    private func row(_ category: CategoryRecord) -> some View {
        let id = category.id ?? -1
        return Button {
            if selected.contains(id) {
                selected.remove(id)
            } else {
                selected.insert(id)
            }
        } label: {
            HStack {
                Text(category.name).foregroundStyle(.primary)
                Spacer()
                if selected.contains(id) {
                    Image(systemName: "checkmark")
                }
            }
        }
    }

    /// Creates the category and checks it; a name already in use (ignoring case, as J2K)
    /// checks that category instead.
    private func create() {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        if let existing = Self.existing(name, in: categories) {
            selected.insert(existing.id ?? -1)
            return
        }
        Task {
            guard let category = try? await app.database.createCategory(named: name) else { return }
            categories.append(category)
            if let id = category.id {
                selected.insert(id)
            }
        }
    }

    static func existing(_ name: String, in categories: [CategoryRecord]) -> CategoryRecord? {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        return categories.first { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }
    }
}

/// J2K's `ChaptersSortBottomSheet`: sort by source, number or date, filter by read,
/// bookmarked and scanlator, display name or number.
struct ChapterOptionsSheet: View {
    let model: MangaDetailsModel
    @State var flags: ChapterFlags
    @State private var excluded: Set<String>

    @Environment(AppModel.self) private var app

    init(model: MangaDetailsModel) {
        self.model = model
        _flags = State(initialValue: model.flags)
        _excluded = State(initialValue: model.excludedScanlators)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Sort by") {
                    Picker("Sort by", selection: $flags.sorting) {
                        Text("By source").tag(ChapterFlags.Sorting.source)
                        Text("By chapter number").tag(ChapterFlags.Sorting.number)
                        Text("By upload date").tag(ChapterFlags.Sorting.uploadDate)
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    Toggle("Newest first", isOn: $flags.sortDescending)
                }
                Section("Filter") {
                    triPicker("Unread", $flags.unreadFilter, only: "Unread", exclude: "Read")
                    triPicker("Bookmarked", $flags.bookmarkedFilter, only: "Bookmarked", exclude: "Not bookmarked")
                }
                ScanlatorFilterSection(scanlators: model.scanlators, excluded: $excluded)
                Section("Display") {
                    Picker("Show", selection: $flags.displayNumber) {
                        Text("Source title").tag(false)
                        Text("Chapter number").tag(true)
                    }
                }
            }
            .navigationTitle("Chapters")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: flags) { _, new in Task { await model.setFlags(new, app: app) } }
            .onChange(of: excluded) { _, new in Task { await model.setExcludedScanlators(new, app: app) } }
        }
    }

    private func triPicker(
        _ title: String,
        _ binding: Binding<ChapterFlags.TriFilter>,
        only: String,
        exclude: String
    ) -> some View {
        Picker(title, selection: binding) {
            Text("All").tag(ChapterFlags.TriFilter.all)
            Text(only).tag(ChapterFlags.TriFilter.only)
            Text(exclude).tag(ChapterFlags.TriFilter.exclude)
        }
    }
}

/// J2K's snackbar with Undo ("Removed from library"); it goes away on its own.
struct UndoSnackbar: View {
    let message: String
    let undo: () -> Void
    let expire: () -> Void

    var body: some View {
        HStack {
            Text(message).font(.subheadline)
            Spacer()
            Button("Undo", action: undo)
                .font(.subheadline.weight(.semibold))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .glassBackground(in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
        .padding(.horizontal)
        .toastTransition()
        .accessibilityElement(children: .contain)
        .task {
            AccessibilityNotification.Announcement(message).post()
            // VoiceOver users get longer to reach Undo.
            try? await Task.sleep(for: .seconds(UIAccessibility.isVoiceOverRunning ? 12 : 5))
            expire()
        }
    }
}
