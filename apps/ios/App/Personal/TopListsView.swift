import MangaData
import SwiftUI

/// Personal top lists: user-named, ordered lists of series. Create, rename, reorder, delete.
struct TopListsView: View {
    @State private var naming: TopList?

    private var store: PersonalStore {
        .shared
    }

    var body: some View {
        List {
            Section {
                ForEach(store.lists) { list in
                    NavigationLink(value: Route.topList(list.id)) {
                        LabeledContent(list.name, value: "\(list.series.count)")
                    }
                    .contextMenu {
                        Button("Rename", systemImage: "pencil") { naming = list }
                    }
                }
                .onMove { store.moveLists(from: $0, to: $1) }
                .onDelete { store.deleteLists(at: $0) }
                Button("New list", systemImage: "plus") { naming = TopList(name: "") }
            } footer: {
                Text("Rank your favourites. Add series from a list, or from a series' page.")
            }
            .themedRows()
        }
        .navigationTitle("Top lists")
        .navigationBarTitleDisplayMode(.inline)
        .themedBackground()
        .toolbar {
            if !store.lists.isEmpty {
                EditButton()
            }
        }
        .topListNaming($naming)
    }
}

/// One top list: its series in rank order. Drag to rerank, swipe to remove, add from the library.
struct TopListView: View {
    let listID: UUID

    @Environment(AppModel.self) private var app
    @State private var resolved: [SeriesKey: ResolvedSeries] = [:]
    @State private var adding = false
    @State private var naming: TopList?

    private var store: PersonalStore {
        .shared
    }

    var body: some View {
        let list = store.list(id: listID)
        List {
            if let list {
                Section {
                    ForEach(Array(list.series.enumerated()), id: \.element) { rank, key in
                        row(rank: rank + 1, key: key)
                    }
                    .onMove { source, destination in
                        var updated = list
                        updated.series = BingeQueueLogic.moving(list.series, from: source, to: destination)
                        store.saveList(updated)
                    }
                    .onDelete { offsets in
                        var updated = list
                        updated.series.remove(atOffsets: offsets)
                        store.saveList(updated)
                    }
                    Button("Add series", systemImage: "plus") { adding = true }
                }
                .themedRows()
            }
        }
        .navigationTitle(list?.name ?? "Top list")
        .navigationBarTitleDisplayMode(.inline)
        .themedBackground()
        .toolbar {
            if let list {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Rename", systemImage: "pencil") { naming = list }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("More")
                }
                if !list.series.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) { EditButton() }
                }
            }
        }
        .sheet(isPresented: $adding) {
            TopListPicker(listID: listID).presentationDetents([.large])
        }
        .topListNaming($naming)
        .task(id: list?.series) { resolved = await ResolvedSeries.load(list?.series ?? [], app: app) }
    }

    @ViewBuilder
    private func row(rank: Int, key: SeriesKey) -> some View {
        if let series = resolved[key], let id = series.manga.id {
            NavigationLink(value: Route.manga(id: id)) {
                HStack(spacing: 10) {
                    Text("\(rank)")
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 24)
                    MangaListRow(
                        title: series.manga.title,
                        coverURL: series.manga.coverURL,
                        referer: app.referer(sourceID: series.manga.source),
                        subtitle: PersonalStore.shared.rating(key).score.map { "Your score: \($0)/10" }
                    )
                }
            }
        } else {
            Text("Series not found").foregroundStyle(.secondary)
        }
    }
}

/// Picks library series to add to a top list; already listed ones show a checkmark.
private struct TopListPicker: View {
    let listID: UUID

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var items: [LibraryManga] = []
    @State private var query = ""

    var body: some View {
        let listed = Set(PersonalStore.shared.list(id: listID)?.series ?? [])
        NavigationStack {
            List(filtered) { item in
                let key = SeriesKey(item.manga)
                Button {
                    Haptics.play(.selection)
                    PersonalStore.shared.toggle(key, in: listID)
                } label: {
                    HStack {
                        MangaListRow(
                            title: item.manga.title,
                            coverURL: item.manga.coverURL,
                            referer: app.referer(sourceID: item.manga.source)
                        )
                        Image(systemName: listed.contains(key) ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(listed.contains(key) ? Color.accentColor : .secondary)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(listed.contains(key) ? .isSelected : [])
            }
            .searchable(text: $query, prompt: "Search library")
            .navigationTitle("Add series")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .task { items = await (try? app.database.library()) ?? [] }
        }
    }

    private var filtered: [LibraryManga] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? items : items.filter { $0.manga.title.localizedCaseInsensitiveContains(trimmed) }
    }
}

/// "Add to top list" for the details page: each list, ticked when the series is on it, and a new one.
struct TopListMenu: View {
    let manga: MangaRecord

    @State private var naming: TopList?

    var body: some View {
        let key = SeriesKey(manga)
        Menu {
            ForEach(PersonalStore.shared.lists) { list in
                Button {
                    PersonalStore.shared.toggle(key, in: list.id)
                } label: {
                    if list.series.contains(key) {
                        Label(list.name, systemImage: "checkmark")
                    } else {
                        Text(list.name)
                    }
                }
            }
            Button("New list…", systemImage: "plus") { naming = TopList(name: "", series: [key]) }
        } label: {
            Label("Top lists", systemImage: "list.number")
        }
        .topListNaming($naming)
    }
}

extension View {
    /// The alert naming a new top list or renaming one.
    func topListNaming(_ list: Binding<TopList?>) -> some View {
        modifier(TopListNaming(list: list))
    }
}

private struct TopListNaming: ViewModifier {
    @Binding var list: TopList?
    @State private var name = ""

    func body(content: Content) -> some View {
        content
            .alert(
                PersonalStore.shared.list(id: list?.id ?? UUID()) == nil ? "New top list" : "Rename list",
                isPresented: Binding(get: { list != nil }, set: {
                    if !$0 {
                        list = nil
                    }
                })
            ) {
                TextField("Name", text: $name)
                Button("Cancel", role: .cancel) { list = nil }
                Button("Save") {
                    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    if var updated = list, !trimmed.isEmpty {
                        updated.name = trimmed
                        PersonalStore.shared.saveList(updated)
                    }
                    list = nil
                }
            }
            .onChange(of: list?.id) { name = list?.name ?? "" }
    }
}
