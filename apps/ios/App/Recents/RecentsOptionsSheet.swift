import SwiftUI

/// J2K's Recents preference keys (`PreferenceKeys.kt`, `PreferencesHelper.kt`).
enum RecentsOptionKeys {
    static let historyGrouping = "group_chapters_history_type"
    static let collapseHistory = "collapse_group_history"
    static let updatesGrouping = "group_chapters_updates_type"
    static let collapseUpdates = "group_chapters_updates"
    static let showReadInAll = "show_read_in_all_recents"
    static let sortFetchedTime = "sort_fetched_time"
    static let showTitleFirst = "show_title_first_in_recents"
    static let showUpdatedTime = "show_updated_time"
    static let showDownloads = "show_dls_in_recents"
    static let showRemoveHistory = "show_rem_history_in_recents"
    static let showReadingStats = "recents_reading_stats"
    static let showToday = "recents_today"
}

/// J2K's `TabbedRecentsOptionsSheet`: General, History and Updates display options.
struct RecentsOptionsSheet: View {
    enum Tab: String, CaseIterable, Identifiable {
        case general = "General", history = "History", updates = "Updates"

        var id: Self {
            self
        }

        /// J2K opens the sheet on the tab of the list being shown.
        init(_ viewType: RecentsViewType) {
            switch viewType {
            case .history: self = .history
            case .updates: self = .updates
            case .grouped, .all: self = .general
            }
        }
    }

    let clearHistory: () -> Void

    @AppStorage(RecentsOptionKeys.historyGrouping) private var historyGrouping: RecentsHistoryGrouping = .byDay
    @AppStorage(RecentsOptionKeys.updatesGrouping) private var updatesGrouping: RecentsHistoryGrouping = .byDay
    @AppStorage(RecentsOptionKeys.collapseHistory) private var collapseHistory = true
    @AppStorage(RecentsOptionKeys.collapseUpdates) private var collapseUpdates = true
    @AppStorage(RecentsOptionKeys.showReadInAll) private var showReadInAll = false
    @AppStorage(RecentsOptionKeys.sortFetchedTime) private var sortFetchedTime = false
    @AppStorage(RecentsOptionKeys.showTitleFirst) private var showTitleFirst = true
    @AppStorage(RecentsOptionKeys.showUpdatedTime) private var showUpdatedTime = true
    @AppStorage(RecentsOptionKeys.showDownloads) private var showDownloads: RecentsDownloadButtons = .all
    @AppStorage(RecentsOptionKeys.showRemoveHistory) private var showRemoveHistory = true
    @AppStorage(RecentsOptionKeys.showReadingStats) private var showReadingStats = true
    @AppStorage(RecentsOptionKeys.showToday) private var showToday = true
    @State private var tab: Tab
    @State private var confirmingClear = false

    init(startingTab: Tab, clearHistory: @escaping () -> Void) {
        _tab = State(initialValue: startingTab)
        self.clearHistory = clearHistory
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
                case .general: general
                case .history: history
                case .updates: updates
                }
            }
            .navigationTitle("Display options")
            .navigationBarTitleDisplayMode(.inline)
            .themedBackground()
        }
    }

    private var general: some View {
        Section {
            Toggle(isOn: $showToday) {
                Text("Today's reading")
                Text("Chapters and time read today, at the top. Tap it for today's chapters.")
            }
            Toggle(isOn: $showReadingStats) {
                Text("Reading stats card")
                Text("Your streak and the last 7 days of reading, above the list.")
            }
            Picker("Show download buttons", selection: $showDownloads) {
                ForEach(RecentsDownloadButtons.allCases) { Text($0.title).tag($0) }
            }
            Toggle("Show title first", isOn: $showTitleFirst)
            Toggle("Show read chapters in Grouped and All", isOn: $showReadInAll)
            Toggle(isOn: $showRemoveHistory) {
                Text("Show remove from history")
                Text("Swipe or hold a history row to remove it.")
            }
        }
        .themedRows()
    }

    @ViewBuilder
    private var history: some View {
        Section {
            Picker("Group chapters", selection: $historyGrouping) {
                ForEach(RecentsHistoryGrouping.allCases) { Text($0.title).tag($0) }
            }
            Toggle("Collapse grouped chapters", isOn: $collapseHistory)
        }
        .themedRows()
        Section {
            Button("Clear history", role: .destructive) { confirmingClear = true }
                .confirmationDialog(
                    "Clear all reading history?",
                    isPresented: $confirmingClear,
                    titleVisibility: .visible
                ) {
                    Button("Clear", role: .destructive, action: clearHistory)
                }
        }
        .themedRows()
    }

    private var updates: some View {
        Section {
            Picker("Group chapters", selection: $updatesGrouping) {
                ForEach(RecentsHistoryGrouping.allCases) { Text($0.title).tag($0) }
            }
            Toggle("Show updated time", isOn: $showUpdatedTime)
            Toggle("Sort by fetched time", isOn: $sortFetchedTime)
            Toggle("Collapse grouped chapters", isOn: $collapseUpdates)
        }
        .themedRows()
    }
}
