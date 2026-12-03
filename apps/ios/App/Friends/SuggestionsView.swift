import SwiftUI

/// Everything suggested to me and by me, and what came of it.
struct SuggestionsView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case forMe = "For me"
        case sent = "Sent"

        var id: String {
            rawValue
        }
    }

    @Environment(AppModel.self) private var app
    @Environment(\.navigate) private var navigate
    @State private var tab = Tab.forMe
    private var store: SuggestionsStore {
        .shared
    }

    var body: some View {
        let rows = tab == .forMe ? store.forMe : store.sent
        List {
            Section {
                Picker("Suggestions", selection: $tab) {
                    ForEach(Tab.allCases) { tab in
                        if tab == .forMe, store.badge > 0 {
                            Text("\(tab.rawValue) (\(store.badge))").tag(tab)
                        } else {
                            Text(tab.rawValue).tag(tab)
                        }
                    }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            }
            if rows.isEmpty, store.loaded {
                ContentUnavailableView(
                    tab == .forMe ? "Nothing suggested to you yet" : "Nothing sent yet",
                    systemImage: tab == .forMe ? "tray" : "paperplane",
                    description: Text("Suggest a manga from its ⋯ menu")
                )
                .listRowBackground(Color.clear)
            }
            ForEach(rows) { suggestion in
                SuggestionRow(suggestion: suggestion, incoming: tab == .forMe)
                    .swipeActions(edge: .trailing) { swipeActions(suggestion) }
            }
        }
        .overlay {
            if !store.loaded, store.loading {
                ProgressView()
            }
        }
        .themedBackground()
        .scrollContentBackground(.hidden)
        .navigationTitle("Suggestions")
        .navigationBarTitleDisplayMode(.inline)
        .animation(.snappy, value: rows.map(\.status))
        .suggestionToast()
        .refreshable { await store.load(app: app, force: true) }
        .task { await store.load(app: app, force: true) }
        .environment(\.suggestionActions, SuggestionActions(
            open: { suggestion in Task { await store.open(suggestion, app: app, navigate: navigate) } },
            add: { suggestion in Task { await store.addToLibrary(suggestion, app: app, navigate: navigate) } },
            answer: { suggestion, status in Task { await store.answer(suggestion, status) } },
            withdraw: { suggestion in Task { await store.withdraw(suggestion) } }
        ))
    }

    @ViewBuilder
    private func swipeActions(_ suggestion: Suggestion) -> some View {
        if tab == .forMe, suggestion.status == .pending {
            Button("Dismiss", systemImage: "xmark") { Task { await store.answer(suggestion, .dismissed) } }
                .tint(.gray)
        } else if tab == .sent, suggestion.status == .pending {
            Button("Withdraw", systemImage: "trash", role: .destructive) { Task { await store.withdraw(suggestion) } }
        }
    }
}

/// What the rows' buttons do, so a row needs no store or navigation of its own.
struct SuggestionActions {
    var open: (Suggestion) -> Void = { _ in }
    var add: (Suggestion) -> Void = { _ in }
    var answer: (Suggestion, SuggestionStatus) -> Void = { _, _ in }
    var withdraw: (Suggestion) -> Void = { _ in }
}

extension EnvironmentValues {
    @Entry var suggestionActions = SuggestionActions()
}

/// Cover, title, source, the other player, note, date, status and the actions.
struct SuggestionRow: View {
    let suggestion: Suggestion
    let incoming: Bool

    @Environment(\.suggestionActions) private var actions
    @Environment(\.palette) private var palette
    private var store: SuggestionsStore {
        .shared
    }

    var body: some View {
        let other = incoming ? suggestion.fromUser : suggestion.toUser
        let player = FriendsStore.shared.arena?.player(other)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Button { actions.open(suggestion) } label: {
                    ArenaCover(key: suggestion.seriesKey, url: suggestion.coverURL, title: suggestion.title)
                        .frame(width: 56)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open \(suggestion.title)")
                VStack(alignment: .leading, spacing: 4) {
                    Text(suggestion.title).font(.headline).lineLimit(2)
                    if let source = suggestion.sourceName {
                        Text(source).font(.caption).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 6) {
                        FriendsAvatar(
                            name: player?.name ?? "?",
                            url: player?.avatarURL,
                            size: 20,
                            color: store.friendsColor(other, palette: palette)
                        )
                        Text("\(incoming ? "From" : "To") \(store.name(of: other))")
                            .font(.caption.weight(.semibold))
                        Text("· \(suggestion.createdAt.formatted(.relative(presentation: .named)))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let note = suggestion.note {
                        Text("“\(note)”").font(.callout).italic().foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                SuggestionStatusChip(status: suggestion.status)
            }
            buttons
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var buttons: some View {
        if incoming {
            HStack(spacing: 8) {
                Button("Open", systemImage: "book") { actions.open(suggestion) }
                if !suggestion.status.accepted {
                    Button("Add to library", systemImage: "plus") { actions.add(suggestion) }
                        .tint(palette.primary)
                }
                if suggestion.status == .pending {
                    Button("Dismiss", systemImage: "xmark") { actions.answer(suggestion, .dismissed) }
                        .tint(.secondary)
                }
                if suggestion.status != .read {
                    Button("Read it", systemImage: "book.closed") { actions.answer(suggestion, .read) }
                        .tint(Color(hex: 0x8B5CF6))
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .labelStyle(.titleAndIcon)
        } else if suggestion.status == .pending {
            Button("Withdraw", systemImage: "arrow.uturn.backward", role: .destructive) {
                actions.withdraw(suggestion)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }
}

/// Pending ⏳ / Added ✓ / Dismissed / Read it 📖.
struct SuggestionStatusChip: View {
    let status: SuggestionStatus

    var body: some View {
        let color: Color = switch status {
        case .pending: .secondary
        case .added: Color(hex: 0x34C759)
        case .dismissed: .gray
        case .read: Color(hex: 0x8B5CF6)
        }
        Text(status == .pending ? "⏳ \(status.label)" : status.label)
            .font(.caption2.weight(.bold))
            .foregroundStyle(status.accepted ? .white : color)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                Capsule().fill(status.accepted ? AnyShapeStyle(color) : AnyShapeStyle(color.opacity(0.15)))
            )
            .fixedSize()
    }
}
