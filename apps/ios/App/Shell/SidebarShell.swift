import MangaData
import SwiftUI
import UIKit

/// The iPad shell in a regular width window: a sidebar with the tabs, the library's categories
/// and the download queue, and the chosen page in the detail column with its own navigation
/// stack. The tabs' stacks are shared with the tab bar, so resizing a window between compact
/// and regular keeps where each tab was.
struct SidebarShell: View {
    @Binding var selection: RootView.Tab
    @Binding var paths: [RootView.Tab: NavigationPath]

    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @State private var item: SidebarItem? = .tab(.library)
    @State private var otherPaths: [SidebarItem: NavigationPath] = [:]
    @State private var categories: [CategoryRecord] = []
    @State private var columns = NavigationSplitViewVisibility.automatic
    @State private var chrome = ShellChrome()
    @State private var width: CGFloat = 0

    /// The series open beside the library in the three-column layout.
    @State private var librarySelection: Int64?

    var body: some View {
        let shown = item ?? .tab(selection)
        Group {
            if LibrarySplit.applies(to: shown, width: width) {
                // Wide windows: sidebar, the library, and the series picked in it.
                NavigationSplitView(columnVisibility: $columns) {
                    sidebar
                } content: {
                    root(shown)
                        .environment(\.libraryOpener, LibraryOpener(selected: librarySelection) { id in
                            librarySelection = id
                            path(for: shown).wrappedValue = NavigationPath([Route.manga(id: id)])
                        })
                        .navigationSplitViewColumnWidth(min: 340, ideal: 420, max: 520)
                } detail: {
                    NavigationStack(path: path(for: shown)) {
                        LibrarySplit.Placeholder().appRoutes()
                    }
                    .id(shown)
                }
            } else {
                NavigationSplitView(columnVisibility: $columns) {
                    sidebar
                } detail: {
                    NavigationStack(path: path(for: shown)) {
                        root(shown).appRoutes()
                    }
                    .id(shown)
                }
            }
        }
        .onChange(of: shown) {
            librarySelection = nil
            if !chrome.readerOpen {
                columns = layout(width: width)
            }
        }
        .environment(chrome)
        // On the split view itself: pages pushed in its detail column do not see environment
        // values set on the column's stack.
        .environment(\.navigate, NavigateAction { route in
            path(for: item ?? .tab(selection)).wrappedValue.append(route)
        })
        .onAppear { item = .tab(selection) }
        .onChange(of: selection) { _, tab in
            // A keyboard shortcut or the starting screen picked a tab.
            if item?.tab != tab {
                item = .tab(tab)
            }
        }
        .onChange(of: item) { _, item in
            if let tab = item?.tab {
                selection = tab
            }
        }
        // The reader takes the whole window, as on the phone.
        .onChange(of: chrome.readerOpen) { _, open in
            withAnimation { columns = open ? .detailOnly : layout(width: width) }
        }
        // The sidebar stays beside the page when there is room (a landscape or large window);
        // otherwise it slides over and back.
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { newWidth in
            width = newWidth
            if !chrome.readerOpen {
                columns = layout(width: newWidth)
            }
        }
        .task {
            for await categories in app.database.observeCategories().replacingErrors() {
                self.categories = categories.filter { $0.id != CategoryRecord.defaultID }
            }
        }
    }

    private var sidebar: some View {
        List(selection: $item) {
            if MediaModeStore.shared.featureEnabled {
                Section {
                    MediaModeSegment()
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
                }
            }
            Section {
                ForEach(preferences.visibleTabs.filter { $0 != .settings }) { tab in
                    Label(tab.title, systemImage: tab.systemImage(mode: MediaModeStore.shared.mode))
                        .badge(tab == .browse ? app.health.problemCount : 0)
                        .tag(SidebarItem.tab(tab))
                }
                Label("Downloads", systemImage: "arrow.down.circle.fill")
                    .badge(app.downloads.queue.count)
                    .tag(SidebarItem.downloads)
                Label(RootView.Tab.settings.title, systemImage: RootView.Tab.settings.systemImage)
                    .badge(app.account.badgeCount)
                    .tag(SidebarItem.tab(.settings))
            }
            if !categories.isEmpty {
                Section("Categories") {
                    ForEach(categories, id: \.id) { category in
                        if let id = category.id {
                            Label(category.name, systemImage: "folder").tag(SidebarItem.category(id))
                        }
                    }
                }
            }
        }
        .navigationTitle(Bundle.main.appDisplayName)
        .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 320)
    }

    @ViewBuilder
    private func root(_ item: SidebarItem) -> some View {
        switch item {
        case let .tab(tab): TabContent(tab: tab)
        case let .category(id):
            LibraryView(categoryID: id)
                .navigationTitle(categories.first { $0.id == id }?.name ?? RootView.Tab.library.title)
        case .downloads: DownloadsView()
        }
    }

    private func layout(width: CGFloat) -> NavigationSplitViewVisibility {
        if LibrarySplit.applies(to: item ?? .tab(selection), width: width) {
            // Library and details first; the sidebar joins when there is room for all three.
            return width >= LibrarySplit.allColumnsWidth ? .all : .doubleColumn
        }
        return width >= 1100 ? .all : .automatic
    }

    private func path(for item: SidebarItem) -> Binding<NavigationPath> {
        if let tab = item.tab {
            return Binding { paths[tab] ?? NavigationPath() } set: { paths[tab] = $0 }
        }
        return Binding { otherPaths[item] ?? NavigationPath() } set: { otherPaths[item] = $0 }
    }
}

/// A row of the iPad sidebar.
enum SidebarItem: Hashable {
    case tab(RootView.Tab)
    /// The library showing one category.
    case category(Int64)
    case downloads

    var tab: RootView.Tab? {
        if case let .tab(tab) = self {
            return tab
        }
        return nil
    }
}

/// What the shell needs to know about the page shown: the iPad sidebar steps aside while the
/// reader is open.
@MainActor
@Observable
final class ShellChrome {
    var readerOpen = false
}

private struct ReaderChrome: ViewModifier {
    @Environment(ShellChrome.self) private var chrome: ShellChrome?

    func body(content: Content) -> some View {
        content
            .onAppear { chrome?.readerOpen = true }
            .onDisappear { chrome?.readerOpen = false }
    }
}

extension View {
    /// Marks the reader, so the iPad shell hides its sidebar while it is open.
    func readerChrome() -> some View {
        modifier(ReaderChrome())
    }
}

extension Bundle {
    /// The app's name on the home screen (Yorin, or Yorin Friends on the friends branch).
    var appDisplayName: String {
        object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Yorin"
    }
}

/// Hardware keyboard shortcuts for the whole app, listed when ⌘ is held on iPad: ⌘1… for the
/// tabs, ⌘F for search and ⌘R to update the library.
private struct ShellKeyCommands: ViewModifier {
    @Binding var selection: RootView.Tab

    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences

    func body(content: Content) -> some View {
        content.background {
            ZStack {
                ForEach(Array(preferences.visibleTabs.enumerated()), id: \.element) { index, tab in
                    Button(tab.title) { selection = tab }
                        .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
                }
                Button("Search") { selection = preferences.showSearchTab ? .search : .browse }
                    .keyboardShortcut("f", modifiers: .command)
                Button("Update library") {
                    Task {
                        await LibraryUpdater.requestNotificationPermission()
                        app.updater.start(app: app, preferences: preferences)
                    }
                }
                .keyboardShortcut("r", modifiers: .command)
                if MediaModeStore.shared.featureEnabled {
                    ForEach(MediaModeStore.shared.visibleModes) { mode in
                        Button(mode.title) { MediaModeSwitch.select(mode) }
                            .keyboardShortcut(mode.shortcut, modifiers: [.control, .command])
                    }
                }
            }
            .opacity(0)
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

extension View {
    func shellKeyCommands(selection: Binding<RootView.Tab>) -> some View {
        modifier(ShellKeyCommands(selection: selection))
    }
}
