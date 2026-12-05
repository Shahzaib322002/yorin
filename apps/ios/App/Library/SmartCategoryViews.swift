import MangaData
import SwiftUI

/// Settings › Library › Categories: the stored categories (add, rename, reorder, delete), smart categories
/// (switch each on or off, edit, reorder, delete) and whether Default hides behind them.
struct SmartCategoriesView: View {
    @Environment(AppModel.self) private var app
    @State private var editing: SmartCategory?
    @State private var categories: [CategoryRecord] = []
    private var store: SmartCategoryStore {
        .shared
    }

    var body: some View {
        @Bindable var store = store
        List {
            CategoriesEditor(categories: categories, showsVisibility: true)
            Section {
                ForEach(store.categories) { category in
                    SmartCategoryRow(category: category) { editing = category }
                }
                .onMove { store.move(from: $0, to: $1) }
                .onDelete { offsets in
                    for index in offsets {
                        store.delete(id: store.categories[index].id)
                    }
                }
                Button("New smart category", systemImage: "plus") {
                    editing = SmartCategory(name: "", rules: [])
                }
            } header: {
                Text("Smart categories")
            } footer: {
                Text("Smart categories fill themselves from rules and show after your categories in the "
                    + "library, marked with \(SmartCategory.marker). Series can't be moved into them by hand.")
            }
            .themedRows()
            Section {
                Toggle("Hide Default when smart categories cover it", isOn: $store.hideCoveredDefault)
            } footer: {
                Text("Default hides while every series in it also shows in a smart category, and comes back as "
                    + "soon as one doesn't. Nothing changes category.")
            }
            .themedRows()
        }
        .navigationTitle("Categories")
        .navigationBarTitleDisplayMode(.inline)
        .themedBackground()
        .toolbar {
            if !categories.isEmpty || !store.categories.isEmpty {
                EditButton()
            }
        }
        .sheet(item: $editing) { category in
            SmartCategoryEditor(category: category)
        }
        .task {
            for await fresh in app.database.observeCategories().replacingErrors() {
                categories = fresh.filter { $0.id != CategoryRecord.defaultID }
            }
        }
    }

    static var summary: String {
        let smart = SmartCategoryStore.shared.categories
        guard !smart.isEmpty else { return "" }
        let shown = smart.count { !$0.hidden }
        return shown == 1 ? "1 smart" : "\(shown) smart"
    }
}

/// A smart category in the settings list: tap to edit, switch to show or hide it in the library.
private struct SmartCategoryRow: View {
    let category: SmartCategory
    let edit: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: edit) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(category.displayName)
                        .foregroundStyle(category.hidden ? Color.secondary : Color.primary)
                    Text(SmartCategoryLogic.summary(category))
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            // Plain, so the switch beside it takes its own taps and the text keeps its colours.
            .buttonStyle(.plain)
            .accessibilityHint("Edits the smart category")
            Toggle("Show in library", isOn: Binding(
                get: { !category.hidden },
                set: { SmartCategoryStore.shared.setHidden(!$0, id: category.id) }
            ))
            .labelsHidden()
        }
    }
}

/// Creating or editing one smart category, with a live count of the series it would hold.
struct SmartCategoryEditor: View {
    @State private var draft: SmartCategory
    private let isNew: Bool

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var library = LibraryModel()
    @State private var confirmingDelete = false

    init(category: SmartCategory) {
        _draft = State(initialValue: category)
        isNew = SmartCategoryStore.shared.categories.allSatisfy { $0.id != category.id }
    }

    var body: some View {
        NavigationStack {
            Form {
                if isNew, draft.rules.isEmpty {
                    presets
                }
                Section {
                    TextField("Name", text: $draft.name)
                    Picker("Series must match", selection: $draft.matchAll) {
                        Text("All rules").tag(true)
                        Text("Any rule").tag(false)
                    }
                    Toggle("Show in library", isOn: Binding(get: { !draft.hidden }, set: { draft.hidden = !$0 }))
                }
                .themedRows()
                rules
                preview
                if !isNew {
                    Section {
                        Button("Delete smart category", role: .destructive) { confirmingDelete = true }
                    }
                    .themedRows()
                }
            }
            .themedBackground()
            .navigationTitle(isNew ? "New smart category" : "Edit smart category")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var saved = draft
                        saved.name = saved.name.trimmingCharacters(in: .whitespaces)
                        SmartCategoryStore.shared.save(saved)
                        Haptics.play(.success)
                        dismiss()
                    }
                    .disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty || draft.rules.isEmpty)
                }
            }
            .confirmationDialog("Delete \(draft.name)?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    SmartCategoryStore.shared.delete(id: draft.id)
                    dismiss()
                }
            } message: {
                Text("The series in it stay in your library.")
            }
        }
        .task { library.start(app: app) }
    }

    private var presets: some View {
        Section("Start from a preset") {
            ForEach(SmartCategoryLogic.presets(stalledDays: LibraryInsightsSettings.shared.stalledDays)) { preset in
                Button {
                    withAnimation(.snappy) {
                        draft.name = preset.name
                        draft.matchAll = preset.matchAll
                        draft.rules = preset.rules
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(preset.name).foregroundStyle(Color.primary)
                        Text(SmartCategoryLogic.presetDescriptions[preset.name] ?? "")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .themedRows()
    }

    private var rules: some View {
        Section {
            ForEach($draft.rules) { $rule in
                SmartRuleRow(rule: $rule, options: options)
            }
            .onDelete { draft.rules.remove(atOffsets: $0) }
            Menu {
                ForEach(SmartRule.Kind.allCases) { kind in
                    Button(kind.title) {
                        withAnimation(.snappy) { draft.rules.append(newRule(kind)) }
                    }
                }
            } label: {
                Label("Add rule", systemImage: "plus.circle")
            }
        } header: {
            Text("Rules")
        } footer: {
            Text("Swipe a rule to remove it.")
        }
        .themedRows()
    }

    private var preview: some View {
        let context = library.smartContext(library.currentContext())
        let matching = library.items.filter { SmartCategoryLogic.matches($0, draft, context) }
        return Section("Matches now") {
            if !library.loaded {
                ProgressView()
            } else if matching.isEmpty {
                Text(draft.rules.isEmpty ? "Add a rule to see what it matches." : "No series match yet.")
                    .foregroundStyle(.secondary)
            } else {
                Text(matching.count == 1 ? "1 series" : "\(matching.count) series")
                    .font(.headline)
                ForEach(matching.prefix(5)) { item in
                    Text(item.manga.displayTitle).lineLimit(1)
                }
                if matching.count > 5 {
                    Text("and \(matching.count - 5) more").foregroundStyle(.secondary)
                }
            }
        }
        .themedRows()
    }

    private var options: SmartRuleRow.Options {
        var genres: [String: String] = [:]
        for item in library.items {
            for genre in (item.manga.genre ?? "").split(separator: ",") {
                let trimmed = genre.trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty, genres[trimmed.lowercased()] == nil {
                    genres[trimmed.lowercased()] = trimmed
                }
            }
        }
        return SmartRuleRow.Options(
            genres: genres.values.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending },
            sources: library.context.sourceNames.sorted { $0.value < $1.value }.map { ($0.key, $0.value) },
            categories: library.categories.map(\.name)
        )
    }

    /// A new rule, with the first genre, source or category picked where it needs one.
    private func newRule(_ kind: SmartRule.Kind) -> SmartRule {
        let options = options
        switch kind {
        case .genreIs, .genreIsNot: return SmartRule(kind, text: options.genres.first ?? "")
        case .sourceIs: return SmartRule(kind, value: options.sources.first?.0 ?? 0)
        case .inCategory: return SmartRule(kind, text: options.categories.first ?? "")
        default: return SmartRule(kind)
        }
    }
}

/// One rule: what it checks and its value.
struct SmartRuleRow: View {
    struct Options {
        var genres: [String] = []
        var sources: [(Int64, String)] = []
        var categories: [String] = []
    }

    @Binding var rule: SmartRule
    let options: Options

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(rule.kind.title).font(.subheadline.weight(.semibold))
            parameter
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var parameter: some View {
        switch rule.kind {
        case .unreadAtLeast:
            Stepper("\(rule.value) chapters", value: number, in: 1 ... 999)
        case .updatedWithin, .lastReadWithin, .lastReadOlderThan:
            Stepper(rule.value == 1 ? "1 day" : "\(rule.value) days", value: number, in: 1 ... 365)
        case .genreIs, .genreIsNot:
            if options.genres.isEmpty {
                TextField("Genre", text: $rule.text)
            } else {
                choice($rule.text, values: withCurrent(options.genres, rule.text).map { ($0, $0) })
            }
        case .sourceIs:
            let current = options.sources.contains { $0.0 == rule.value } ? [] : [(rule.value, "Source \(rule.value)")]
            choice($rule.value, values: options.sources + current)
        case .trackerStatus:
            choice($rule.value, values: TrackStatusBadge.allCases.map { (Int64($0.rawValue), $0.title) })
        case .sourceStatus:
            choice($rule.value, values: SmartRule.sourceStatuses)
        case .inCategory:
            if options.categories.isEmpty, rule.text.isEmpty {
                Text("You have no categories yet.").foregroundStyle(.secondary)
            } else {
                choice($rule.text, values: withCurrent(options.categories, rule.text).map { ($0, $0) })
            }
        case .hasUnread, .downloaded:
            EmptyView()
        }
    }

    private var number: Binding<Int> {
        Binding(get: { Int(rule.value) }, set: { rule.value = Int64($0) })
    }

    /// Keeps a value synced from another device selectable even when this library lacks it.
    private func withCurrent(_ values: [String], _ current: String) -> [String] {
        current.isEmpty || values.contains(current) ? values : [current] + values
    }

    private func choice<Value: Hashable>(_ selection: Binding<Value>, values: [(Value, String)]) -> some View {
        Picker("Value", selection: selection) {
            ForEach(values, id: \.0) { value, title in
                Text(title).tag(value)
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
    }
}
