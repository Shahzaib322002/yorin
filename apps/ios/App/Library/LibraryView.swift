import MangaCore
import MangaData
import SwiftUI

/// J2K's Library tab: every category in one scrolling list with collapsible headers (or one
/// category at a time), grid or list layouts with badges, search, multi-select, J2K's filter bar
/// and the filter/sort/display sheet. Above the categories: a summary and the manga being read.
struct LibraryView: View {
    /// Shows only this category, without the overview and category tabs (the iPad sidebar's
    /// category rows).
    var categoryID: Int64?

    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.navigate) private var navigate
    @Environment(\.libraryOpener) private var opener
    @State private var model = LibraryModel()
    @AppStorage(LibraryHomeSettings.cardsKey) private var showsCardsButton = true
    @AppStorage(LibraryHomeSettings.cardsSectionKey) private var showsCardsSection = true
    @State private var query = ""
    @State private var showingOptions = false
    /// J2K's filter bar under the toolbar; it starts open when filters are on, as J2K's does.
    @State private var showingFilters = false
    @State private var shownInitialFilters = false
    @State private var selecting = false
    @State private var selection: Set<Int64> = []
    @State private var showingMove = false
    @State private var singleCategory: Int64?
    /// Which way the last category switch went, for the page's slide.
    @State private var pageForward = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The smart category being created or edited from a category header.
    @State private var editingSmart: SmartCategory?
    /// The default category's own sort (J2K's `default_manga_order`); the others keep theirs in
    /// the database.
    @AppStorage("default_manga_order") private var defaultSort = ""
    private var sections: LibrarySectionsStore {
        .shared
    }

    var body: some View {
        let groups = model.groups(
            preferences: preferences,
            query: query,
            defaultSort: defaultSort,
            hidingCategories: categoryID == nil
        )
        let narrowed = !query.isEmpty || preferences.libraryFilters().activeCount > 0
        let layout = preferences.categoryLayout
        // One category at a time (Tabs or Title only), swiped between under a pinned header.
        let paged = categoryID == nil && layout != .sections && groups.count > 1
        let groupIDs = groups.map(\.id)
        let selectedTab = LibraryCategoryPaging.selection(singleCategory, current: groupIDs)
        let shown = if let categoryID {
            groups.filter { $0.id == categoryID }
        } else if preferences.showAllCategories {
            // While searching or filtering, categories without matches step aside.
            groups.filter { !narrowed || !$0.items.isEmpty }
        } else {
            groups.filter { $0.id == selectedTab }
        }
        ScrollView {
            // In the content rather than a top inset, which would push the large title away.
            if showingFilters, !selecting {
                LibraryFilterBar(seriesTypes: model.seriesTypes, hasTracking: hasTracking)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            if categoryID == nil, model.loaded, query.isEmpty, !selecting {
                // Recommendations friends sent (Yorin account); nothing when there are none.
                FromFriendsRow(mode: .manga).padding(.top, 6).padding(.bottom, 4)
            }
            if categoryID == nil, model.loaded, !model.items.isEmpty, query.isEmpty, !selecting {
                HabitsHeader().padding(.horizontal).padding(.top, 4)
            }
            if categoryID == nil, model.loaded, !model.items.isEmpty, query.isEmpty, !selecting,
               !sections.visible.isEmpty || (Social.isEnabled && showsCardsSection) {
                LibraryOverview(
                    items: model.items,
                    sections: sections.visible,
                    upNext: model.upNext,
                    narrowed: narrowed
                ) {
                    app.referer(sourceID: $0.manga.source)
                }
            }
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: pinnedViews) {
                if paged, let group = shown.first {
                    Section {
                        page(group, ids: groupIDs, narrowed: narrowed)
                    } header: {
                        VStack(spacing: 0) {
                            if layout == .tabs {
                                LibraryCategoryTabs(
                                    groups: groups,
                                    selected: selectedTab,
                                    showCounts: preferences.categoryItemCounts
                                ) { select($0, ids: groupIDs) }
                            }
                            header(group, collapsed: false, pageIDs: groupIDs)
                        }
                        .libraryPinnedGlass(enabled: sticks)
                    }
                } else {
                    sectionList(shown, groups: groups, narrowed: narrowed)
                }
            }
            .padding(.bottom, 16)
            // Series leaving or joining a category (removed, read, re-sorted) move into place.
            .motionAnimation(value: shown.map { $0.items.map(\.id) })
            emptyState(groups: groups, narrowed: narrowed)
        }
        .libraryMeasuringBar()
        #if DEBUG
            .defaultScrollAnchor(LibraryNavDebugSeed.scrolled ? .bottom : nil)
        #endif
            .onChange(of: groupIDs) { old, new in
                // A selected category that disappears hands over to its neighbour.
                if singleCategory != nil {
                    singleCategory = LibraryCategoryPaging.selection(singleCategory, previous: old, current: new)
                }
            }
            .themedBackground()
            .backedTopBar(sticks: sticks)
            .searchable(text: $query, prompt: "Search library")
            .refreshable {
                // J2K's pull to refresh starts a library update and lets go at once.
                Haptics.play(.press)
                await LibraryUpdater.requestNotificationPermission()
                app.updater.start(app: app, preferences: preferences)
            }
            // Floating over the bottom, as the details page's read button, so it stays in view.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let progress = app.updater.progress {
                    LibraryUpdateBanner(progress: progress) { app.updater.cancel() }
                        .padding(.bottom, 6)
                        .toastTransition()
                }
            }
            .motionAnimation(value: app.updater.progress == nil)
            .toolbar { toolbar }
        #if DEBUG
            .libraryTrackingDebugOpen()
        #endif
            // The selection actions live in the bottom toolbar, which the tab bar would cover.
            .toolbar(selecting ? .hidden : .automatic, for: .tabBar)
            .sheet(isPresented: $showingOptions) {
                LibraryOptionsSheet(categories: model.categories) {
                    model.resetCategorySorts(defaultSort: $defaultSort, app: app)
                }
                .presentationDetents([.medium, .large]).formSheetSizing()
            }
            .sheet(isPresented: $showingMove) {
                CategoryPicker(categories: model.categories, selected: [], confirmTitle: "Move") { chosen in
                    Task {
                        try? await app.database.setCategories(mangaIDs: Array(selection), categoryIDs: Array(chosen))
                        endSelection()
                    }
                }
                .presentationDetents([.medium]).formSheetSizing()
            }
            .sheet(item: $editingSmart) { SmartCategoryEditor(category: $0) }
            .task {
                if categoryID == nil {
                    Social.features?.libraryDidAppear(navigate: navigate)
                }
                model.start(app: app)
                if !shownInitialFilters {
                    shownInitialFilters = true
                    showingFilters = preferences.libraryFilters().activeCount > 0
                }
            }
            .onChange(of: app.downloads.downloaded) { model.refresh(app: app) }
            .onChange(of: sections.isOn(.upNext)) { model.refresh(app: app) }
            .onChange(of: sections.upNextDays) { model.refresh(app: app) }
    }

    private var sticks: Bool {
        preferences.categoryHeaderBehaviour == .stick
    }

    private var pinnedViews: PinnedScrollableViews {
        sticks ? [.sectionHeaders] : []
    }

    private var hasTracking: Bool {
        TrackerID.mangaTrackers.contains { app.tracking.isLoggedIn($0) }
    }

    // MARK: Pieces

    /// Category layout Sections: every category in one list with collapsible headers.
    private func sectionList(_ shown: [LibraryLogic.Group], groups: [LibraryLogic.Group], narrowed: Bool) -> some View {
        ForEach(shown) { group in
            let collapsed = categoryID == nil && preferences.showAllCategories
                && preferences.collapsedCategories.contains(String(group.id))
            Section {
                if !collapsed {
                    if group.items.isEmpty {
                        if !narrowed, !model.items.isEmpty {
                            EmptyCategoryNote()
                        }
                    } else {
                        items(group.items)
                    }
                }
            } header: {
                if categoryID == nil, preferences.showAllCategories,
                   groups.count > 1 || group.id != CategoryRecord.defaultID {
                    header(group, collapsed: collapsed)
                        .libraryPinnedGlass(enabled: sticks)
                }
            }
        }
    }

    /// Category layouts Tabs and Title only: the selected category's series, swiped left or right to the
    /// next or previous category.
    private func page(_ group: LibraryLogic.Group, ids: [Int64], narrowed: Bool) -> some View {
        VStack(spacing: 0) {
            if group.items.isEmpty {
                if !narrowed, !model.items.isEmpty {
                    EmptyCategoryNote()
                }
            } else {
                items(group.items)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 320, alignment: .top)
        .id(group.id)
        .transition(reduceMotion ? .opacity : .push(from: pageForward ? .trailing : .leading))
        .contentShape(Rectangle())
        .simultaneousGesture(
            DragGesture(minimumDistance: 30).onEnded { value in
                let dx = value.translation.width
                guard abs(dx) > 60, abs(dx) > abs(value.translation.height) * 1.5,
                      let next = LibraryCategoryPaging.neighbor(of: group.id, in: ids, step: dx < 0 ? 1 : -1)
                else { return }
                select(next, ids: ids)
            }
        )
    }

    private func select(_ id: Int64, ids: [Int64]) {
        let from = LibraryCategoryPaging.selection(singleCategory, current: ids).flatMap(ids.firstIndex(of:)) ?? 0
        pageForward = (ids.firstIndex(of: id) ?? 0) >= from
        Haptics.play(.selection)
        Motion.animate { singleCategory = id }
    }

    @ViewBuilder
    private func items(_ items: [LibraryManga]) -> some View {
        if preferences.libraryLayout == .list {
            let card = palette.card(dark: colorScheme == .dark)
            let accent = palette.readableAccent(on: card)
            LazyVStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    cell(item, inList: true) {
                        LibraryListRow(
                            item: item,
                            referer: app.referer(sourceID: item.manga.source),
                            sourceName: model.context.sourceNames[item.manga.source],
                            badges: selecting ? CoverBadges() : badges(item),
                            accent: accent
                        )
                    }
                    if index < items.count - 1 {
                        Divider()
                            .overlay(palette.onSurface.opacity(0.06))
                            .padding(.leading, 72)
                    }
                }
            }
            .background(card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        } else {
            // Narrower than Browse's minimum, as the library's wider margins and gutters would
            // otherwise lose a column on phones.
            LazyVGrid(columns: gridColumns(size: preferences.gridSize, width: 108, spacing: 12), spacing: 16) {
                ForEach(items) { item in
                    cell(item, inList: false) {
                        MangaGridCell(
                            title: item.manga.displayTitle,
                            coverURL: item.manga.coverURL,
                            referer: app.referer(sourceID: item.manga.source),
                            layout: preferences.libraryLayout,
                            badges: badges(item)
                        )
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 2)
            .padding(.bottom, 12)
        }
    }

    @ViewBuilder
    private func cell(_ item: LibraryManga, inList: Bool, @ViewBuilder label: () -> some View) -> some View {
        if selecting {
            let selected = selection.contains(item.id)
            Button {
                withAnimation(.snappy(duration: 0.2)) {
                    if selected {
                        selection.remove(item.id)
                    } else {
                        selection.insert(item.id)
                    }
                }
            } label: {
                label()
                    .scaleEffect(selected && !inList ? 0.93 : 1)
                    .background(inList && selected ? palette.primary.opacity(0.12) : .clear)
                    .overlay(alignment: inList ? .trailing : .topTrailing) {
                        selectionMark(selected)
                            .padding(inList ? 14 : 6)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
        } else if let opener {
            openerCell(item, opener: opener, inList: inList, label: label)
        } else {
            NavigationLink(value: Route.manga(id: item.id)) { label() }
                .buttonStyle(PressableStyle())
                .contextMenu { contextMenu(item) }
                .accessibilityAction(named: "Update") { Task { await updateManga(item.manga) } }
                .accessibilityAction(named: "Remove from library") { removeFromLibrary([item.id]) }
        }
    }

    private func selectionMark(_ selected: Bool) -> some View {
        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
            .font(.title3.weight(.semibold))
            .symbolRenderingMode(.palette)
            .foregroundStyle(
                selected ? palette.onPrimary : Color.white,
                selected ? palette.primary : Color.black.opacity(0.25)
            )
            .background(Circle().fill(selected ? palette.primary : Color.black.opacity(0.25)).padding(2))
            .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
            .contentTransition(.symbolEffect(.replace))
    }

    @ViewBuilder
    private func contextMenu(_ item: LibraryManga) -> some View {
        Button("Select", systemImage: "checkmark.circle") {
            withAnimation(.snappy) {
                selecting = true
                selection = [item.id]
            }
        }
        Button("Update", systemImage: "arrow.clockwise") {
            Task { await updateManga(item.manga) }
        }
        BingeQueueButton(manga: item.manga)
        Button("Remove from library", systemImage: "heart.slash", role: .destructive) {
            removeFromLibrary([item.id])
        }
    }

    private func updateManga(_ manga: MangaRecord) async {
        await LibraryUpdater.requestNotificationPermission()
        if let source = app.catalog(id: manga.source),
           let update = try? await source.mangaUpdate(
               manga.sManga,
               chapters: [],
               fetchDetails: false,
               fetchChapters: true
           ),
           !update.chapters.isEmpty {
            _ = try? await app.database.syncChapters(update.chapters, manga: manga)
        }
    }

    /// - Parameter pageIDs: the categories swiped between, in the one-at-a-time layouts (no collapsing there).
    private func header(_ group: LibraryLogic.Group, collapsed: Bool, pageIDs: [Int64]? = nil) -> some View {
        let collapsible = pageIDs == nil
        return LibraryCategoryHeader(
            category: group.category,
            count: group.items.count,
            showCount: preferences.categoryItemCounts,
            collapsed: collapsed,
            collapsible: collapsible,
            sort: LibraryLogic.sortMode(
                of: group.category,
                fallback: preferences.librarySortMode,
                defaultCode: defaultSort
            ),
            toggle: {
                guard collapsible else { return }
                let key = String(group.id)
                Haptics.play(.selection)
                Motion.animate {
                    if collapsed {
                        preferences.collapsedCategories.remove(key)
                    } else {
                        preferences.collapsedCategories.insert(key)
                    }
                }
            },
            setSort: { sort in
                withAnimation(.snappy) {
                    model.setSort(
                        sort,
                        of: group.category,
                        preferences: preferences,
                        defaultSort: $defaultSort,
                        app: app
                    )
                }
            },
            update: { app.updater.start(app: app, preferences: preferences, categoryID: group.id) },
            editSmart: SmartCategoryStore.shared.category(groupID: group.id).map { smart in { editingSmart = smart } },
            newSmart: { editingSmart = SmartCategory(name: "", rules: []) },
            page: pageIDs.map { ids in
                { step in
                    if let next = LibraryCategoryPaging.neighbor(of: group.id, in: ids, step: step) {
                        select(next, ids: ids)
                    }
                }
            }
        )
    }

    @ViewBuilder
    private func emptyState(groups: [LibraryLogic.Group], narrowed: Bool) -> some View {
        if model.loaded, model.items.isEmpty {
            ContentUnavailableView {
                Label("Your library is empty", systemImage: "books.vertical")
                    .foregroundStyle(palette.readableAccent(on: palette.background), Color.primary)
            } description: {
                Text("Add manga from Browse and they will show up here, sorted into your categories.")
            }
            .padding(.top, 60)
        } else if model.loaded, narrowed, groups.allSatisfy(\.items.isEmpty) {
            if query.isEmpty {
                ContentUnavailableView {
                    Label("No matches", systemImage: "line.3.horizontal.decrease.circle")
                } description: {
                    Text("No manga in your library match the filters.")
                } actions: {
                    Button("Clear filters") { withAnimation(.snappy) { preferences.clearLibraryFilters() } }
                        .buttonStyle(.borderedProminent)
                        .foregroundStyle(palette.onPrimary)
                }
                .padding(.top, 40)
            } else {
                ContentUnavailableView {
                    Label("No results for \"\(query)\"", systemImage: "magnifyingglass")
                } description: {
                    Text("Check the spelling or try a new search. Or let the library pick something for you.")
                } actions: {
                    NavigationLink("Surprise me", value: Route.surpriseMe).buttonStyle(.bordered)
                }
                .padding(.top, 40)
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if selecting {
            ToolbarItem(placement: .topBarLeading) {
                Button("Done") { endSelection() }
            }
            ToolbarItem(placement: .topBarTrailing) {
                let all = Set(model.items.map(\.id))
                Button(selection == all ? "Deselect all" : "Select all") {
                    withAnimation(.snappy(duration: 0.2)) { selection = selection == all ? [] : all }
                }
            }
            ToolbarItem(placement: .bottomBar) {
                HStack {
                    Button("Move", systemImage: "folder") { showingMove = true }
                        .disabled(model.categories.isEmpty || selection.isEmpty)
                    Spacer()
                    Button("Mark read", systemImage: "eye") { Task { await markSelection(read: true) } }
                    Spacer()
                    Button("Mark unread", systemImage: "eye.slash") { Task { await markSelection(read: false) } }
                    Spacer()
                    Button("Remove", systemImage: "heart.slash", role: .destructive) {
                        removeFromLibrary(Array(selection))
                        endSelection()
                    }
                }
                .disabled(selection.isEmpty)
            }
        } else {
            ToolbarItem(placement: .topBarLeading) {
                filterButton
            }
            if let social = Social.features {
                ToolbarItem(placement: .topBarTrailing) {
                    social.libraryArenaButton()
                }
                if showsCardsButton, social.isConfigured {
                    ToolbarItem(placement: .topBarTrailing) {
                        social.libraryCardsButton()
                    }
                }
            }
            if !app.downloads.queue.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        DownloadsView()
                    } label: {
                        Image(systemName: "arrow.down.circle.fill").symbolEffect(.pulse)
                    }
                    .accessibilityLabel("Downloads")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                LibraryUpdateMenu(libraryExtras: true)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingOptions = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                }
                .accessibilityLabel("Filter, sort and display")
            }
        }
    }
}

extension LibraryView {
    private var filterButton: some View {
        let active = preferences.libraryFilters().activeCount
        return Button {
            withAnimation(.snappy(duration: 0.25)) { showingFilters.toggle() }
        } label: {
            Image(systemName: active > 0 || showingFilters
                ? "line.3.horizontal.decrease.circle.fill"
                : "line.3.horizontal.decrease.circle")
                .overlay(alignment: .topTrailing) {
                    if active > 0 {
                        Text("\(active)")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(palette.onPrimary)
                            .padding(.horizontal, 4)
                            .frame(minWidth: 16, minHeight: 16)
                            .background(palette.primary, in: Capsule())
                            .offset(x: 8, y: -6)
                    }
                }
        }
        .accessibilityLabel(showingFilters ? "Hide filters" : "Show filters")
        .accessibilityValue(active > 0 ? "\(active) active" : "")
    }

    private func removeFromLibrary(_ ids: [Int64]) {
        Haptics.play(.success)
        Task {
            for id in ids {
                try? await app.database.setFavorite(mangaID: id, false)
            }
            MediaModeStore.shared.libraryChanged()
        }
    }

    private func badges(_ item: LibraryManga) -> CoverBadges {
        let insights = LibraryInsightsSettings.shared
        let status = insights.statusBadges ? TrackStatusBadge.summary(model.context.tracks[item.id] ?? []) : nil
        return CoverBadges(
            unread: item.unread,
            showUnread: preferences.unreadBadge,
            downloadedMark: preferences.downloadBadge && model.context.downloadedIDs.contains(item.id),
            local: item.manga.source == LocalSource.sourceID,
            status: status?.isShownOnCovers == true ? status : nil,
            stalled: insights.activeStalledDays.map { LibraryLogic.isStalled(item, days: $0, now: .now) } ?? false
        )
    }

    /// Beside a details column (iPad): a series shows there instead of being pushed.
    private func openerCell(
        _ item: LibraryManga,
        opener: LibraryOpener,
        inList: Bool,
        @ViewBuilder label: () -> some View
    ) -> some View {
        Button { opener.open(item.id) } label: {
            label()
                .overlay {
                    if opener.selected == item.id {
                        RoundedRectangle(cornerRadius: inList ? 0 : 10, style: .continuous)
                            .strokeBorder(palette.primary, lineWidth: 2.5)
                            .padding(inList ? 0 : -3)
                    }
                }
        }
        .buttonStyle(PressableStyle())
        .accessibilityAddTraits(opener.selected == item.id ? .isSelected : [])
        .contextMenu { contextMenu(item) }
        .accessibilityAction(named: "Update") { Task { await updateManga(item.manga) } }
        .accessibilityAction(named: "Remove from library") { removeFromLibrary([item.id]) }
    }

    private func markSelection(read: Bool) async {
        Haptics.play(.toggle)
        for id in selection {
            let chapters = await (try? app.database.chapters(mangaID: id)) ?? []
            try? await app.database.setRead(chapterIDs: chapters.compactMap(\.id), read)
            if read {
                app.tracking.chaptersMarkedRead(chapters, app: app)
            }
        }
        endSelection()
    }

    private func endSelection() {
        withAnimation(.snappy) {
            selecting = false
            selection = []
        }
    }
}

private extension View {
    /// Something behind the status bar and toolbar while the content scrolls under them: the system's hard
    /// scroll-edge effect on iOS 26, the standard bar material before.
    @ViewBuilder
    func backedTopBar(sticks: Bool) -> some View {
        if sticks {
            self
        } else if #available(iOS 26.0, *) {
            scrollEdgeEffectStyle(.hard, for: .top)
        } else {
            toolbarBackground(.visible, for: .navigationBar)
        }
    }
}
