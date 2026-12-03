import MangaData
import SwiftUI

/// "More like this" on manga details, under the header: AniList's recommendations for the
/// series, as a row of covers behind a header that expands and collapses it. The choice is
/// remembered for every series; AniList is only asked once the row is expanded. Tapping a
/// cover searches the installed sources for its title, to add it from there.
struct MoreLikeThisSection: View {
    let manga: MangaRecord
    let model: RecommendationsModel

    @Environment(AppModel.self) private var app
    @AppStorage(DetailsExtras.moreLikeThisExpandedKey) private var expanded = true

    /// What the loading task waits on: the series while expanded, nothing while collapsed.
    static func loadKey(expanded: Bool, mangaID: Int64?) -> Int64? {
        expanded ? mangaID : nil
    }

    var body: some View {
        Section {
            // On the header row, which is always there, so the load runs once.
            header
                .task(id: Self.loadKey(expanded: expanded, mangaID: manga.id)) {
                    guard expanded else { return }
                    await load()
                }
            if expanded {
                content
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private var header: some View {
        Button {
            Haptics.play(.toggle)
            Motion.animate { expanded.toggle() }
        } label: {
            HStack {
                Text("More like this")
                    .font(.headline)
                    .foregroundStyle(.primary)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("More like this")
        .accessibilityValue(expanded ? "Expanded" : "Collapsed")
        .accessibilityHint(expanded ? "Hides the recommendations" : "Shows recommendations from AniList")
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("more-like-this")
        .modifier(PlainExtrasRow())
    }

    private var content: some View {
        Group {
            switch model.phase {
            case .idle, .loading:
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .accessibilityLabel("Loading recommendations")
            case let .loaded(items):
                MoreLikeThisCovers(items: items)
            case .empty:
                message("No recommendations on AniList")
            case .failed:
                HStack {
                    message("Couldn't load recommendations")
                    Button("Retry") {
                        Task { await load() }
                    }
                    .font(.footnote.weight(.semibold))
                    .buttonStyle(.borderless)
                    .padding(.trailing, 20)
                }
            }
        }
        .padding(.bottom, 6)
        .modifier(PlainExtrasRow())
        .motionAnimation(value: model.phase)
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
    }

    private func load() async {
        await model.load(manga: manga, database: app.database)
    }
}

/// The covers themselves, scrolling sideways.
private struct MoreLikeThisCovers: View {
    let items: [Recommendation]

    @Environment(\.navigate) private var navigate

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 12) {
                ForEach(items) { item in
                    card(item)
                }
            }
            .padding(.horizontal, 20)
        }
    }

    /// English instead of romaji when that's on and AniList has a different English title.
    private func title(_ item: Recommendation) -> String {
        TitleAliases.shared.englishOn ? item.englishTitle ?? item.title : item.title
    }

    private func card(_ item: Recommendation) -> some View {
        Button {
            navigate(.globalSearch(query: title(item)))
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                CoverImage(url: item.cover, cornerRadius: 6)
                    .frame(width: 90)
                Text(title(item))
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.leading)
            }
            .frame(width: 90)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title(item))
        .accessibilityHint("Searches your sources for this series")
    }
}

/// A full-width row on the page background, as the row of covers has always sat.
private struct PlainExtrasRow: ViewModifier {
    func body(content: Content) -> some View {
        content
            .listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }
}
