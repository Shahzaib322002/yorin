import SwiftUI

/// Arena section 14, after the Feed: new suggestions for me, the open ones "From <name>" with
/// their actions (README v9), the latest events, "See all".
struct ArenaSuggestionsCard: View {
    @Environment(AppModel.self) private var app
    @Environment(\.navigate) private var navigate
    private var store: SuggestionsStore {
        .shared
    }

    var body: some View {
        if let me = store.me {
            let events = SuggestionRules.events(store.all, me: me, name: store.name(of:))
            let badge = store.badge
            LeagueCard(
                title: "Suggestions",
                systemImage: "tray.full.fill",
                trailing: badge > 0 ? "\(badge) new" : nil
            ) {
                Text(badge > 0 ? "\(badge) new for you" : "Nothing new for you")
                    .font(.subheadline.weight(.semibold))
                if events.isEmpty {
                    Text("Suggest a manga from its ⋯ menu").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(SuggestionRules.open(store.all, me: me)) { suggestion in
                    ArenaSuggestionRow(suggestion: suggestion, from: store.name(of: suggestion.fromUser))
                }
                .environment(\.suggestionActions, SuggestionActions(
                    open: { suggestion in Task { await store.open(suggestion, app: app, navigate: navigate) } },
                    add: { suggestion in navigate(.globalSearch(query: suggestion.title)) },
                    answer: { suggestion, status in Task { await store.answer(suggestion, status) } }
                ))
                ForEach(events) { event in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(event.emoji)
                        (Text(event.text)
                            + Text(" · \(event.date.formatted(.relative(presentation: .named)))")
                            .foregroundStyle(.secondary))
                            .font(.subheadline)
                            .lineLimit(2)
                    }
                }
                NavigationLink(value: Route.suggestions) {
                    Text("See all").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
        }
    }
}

/// A compact "From Kai" row: cover, title, source, note, and Add / Dismiss / Read it.
private struct ArenaSuggestionRow: View {
    let suggestion: Suggestion
    let from: String

    @Environment(\.suggestionActions) private var actions
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Button { actions.open(suggestion) } label: {
                ArenaCover(key: suggestion.seriesKey, url: suggestion.coverURL, title: suggestion.title)
                    .frame(width: 40)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open \(suggestion.title)")
            VStack(alignment: .leading, spacing: 4) {
                Text("From \(from)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(suggestion.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                if let source = suggestion.sourceName {
                    Text(source).font(.caption2).foregroundStyle(.secondary)
                }
                if let note = suggestion.note {
                    Text("“\(note)”").font(.caption).italic().foregroundStyle(.secondary).lineLimit(2)
                }
                HStack(spacing: 6) {
                    if suggestion.status == .pending {
                        Button("Add", systemImage: "plus") { actions.add(suggestion) }
                            .tint(palette.primary)
                        Button("Dismiss", systemImage: "xmark") { actions.answer(suggestion, .dismissed) }
                            .tint(.secondary)
                    }
                    Button("Read it", systemImage: "book.closed") { actions.answer(suggestion, .read) }
                        .tint(Color(hex: 0x8B5CF6))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .labelStyle(.titleAndIcon)
            }
            Spacer(minLength: 0)
            SuggestionStatusChip(status: suggestion.status)
        }
        .accessibilityElement(children: .contain)
    }
}

/// 📬 in the Arena's toolbar, with the number of new suggestions.
struct SuggestionsToolbarButton: View {
    @Environment(\.palette) private var palette
    private var store: SuggestionsStore {
        .shared
    }

    var body: some View {
        NavigationLink(value: Route.suggestions) {
            Image(systemName: "tray")
                .overlay(alignment: .topTrailing) {
                    if store.badge > 0 {
                        Text("\(store.badge)")
                            .font(.system(size: 10, weight: .heavy, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 4)
                            .frame(minWidth: 15, minHeight: 15)
                            .background(Color(hex: 0xFF3B5C), in: Capsule())
                            .offset(x: 9, y: -7)
                            .numericTransition(store.badge)
                    }
                }
        }
        .accessibilityLabel("Suggestions")
        .accessibilityValue(store.badge > 0 ? "\(store.badge) new" : "")
    }
}

/// "📬 N new suggestions" under the library card's quest pills.
struct SuggestionsChip: View {
    let count: Int

    var body: some View {
        NavigationLink(value: Route.suggestions) {
            HStack(spacing: 5) {
                Text("📬")
                Text(count == 1 ? "1 new suggestion" : "\(count) new suggestions")
                    .font(.system(size: 12, weight: .heavy, design: .rounded))
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).opacity(0.6)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(.white.opacity(0.16)))
            .overlay(Capsule().strokeBorder(.white.opacity(0.3), lineWidth: 1))
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(count == 1 ? "1 new suggestion" : "\(count) new suggestions")
    }

    /// The space the chip takes at the bottom of the card.
    static let height: CGFloat = 28
}
