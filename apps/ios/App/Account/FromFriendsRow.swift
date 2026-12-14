import SwiftUI
import YorinAccount

/// "From friends" at the top of a library: the unseen recommendations for that mode as a horizontal row (cover,
/// title, who sent it, the note). A tap opens the title by the contract's open rule and marks it seen; the close
/// button marks the whole row seen (they stay under Settings › Friends › For you). Nothing shows when signed out or
/// when there is nothing new.
struct FromFriendsRow: View {
    let mode: MediaMode

    @Environment(AppModel.self) private var app
    @Environment(\.navigate) private var navigate
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @State private var opening: String?
    @State private var marks = RecommendationLibrary()

    var body: some View {
        let account = app.account
        let recommendations = account.unseenInbox(for: mode, mediaEnabled: MediaModeStore.shared.featureEnabled)
        if !recommendations.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "person.2.fill").foregroundStyle(.pink)
                    Text("From friends").font(.title3.weight(.bold)).accessibilityAddTraits(.isHeader)
                    Text("\(recommendations.count)")
                        .font(.footnote.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("See all") { navigate(.accountFriends) }
                        .font(.subheadline.weight(.semibold))
                    Button {
                        Haptics.play(.selection)
                        Task { await account.markSeen(recommendations) }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(.primary.opacity(0.08)))
                    }
                    .accessibilityLabel("Dismiss From friends")
                }
                .padding(.horizontal, 16)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(recommendations) { recommendation in
                            Button {
                                open(recommendation)
                            } label: {
                                card(recommendation, sender: account.name(of: recommendation.sender))
                            }
                            .buttonStyle(.plain)
                            .overlay(alignment: .bottomLeading) {
                                coverMark(recommendation)
                            }
                            .contextMenu {
                                Button("Mark as seen", systemImage: "checkmark") {
                                    Task { await account.markSeen(recommendation) }
                                }
                            }
                            .transition(.scale(scale: 0.9).combined(with: .opacity))
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 2)
                }
                .scrollTargetBehavior(.viewAligned)
            }
            .animation(Motion.list, value: recommendations.map(\.id))
            .task(id: "\(recommendations.map(\.id))-\(MediaModeStore.shared.libraryVersion)") {
                await marks.refresh(recommendations, app: app)
            }
            .transition(.opacity.combined(with: .move(edge: .top)))
            .accessibilityIdentifier("library.fromFriends")
        }
    }

    /// "In library" on the cover, or a + that adds the title without opening it (it opens the title when it can't be
    /// added without choosing).
    @ViewBuilder
    private func coverMark(_ recommendation: AccountRecommendation) -> some View {
        switch marks.status(recommendation) {
        case .inLibrary:
            Image(systemName: "checkmark")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Circle().fill(.green))
                .padding(14)
                .accessibilityLabel("In library")
        case .addable, .needsOpen:
            Button {
                if case .addable = marks.status(recommendation) {
                    Task { await marks.add(recommendation, app: app) }
                } else {
                    open(recommendation)
                }
            } label: {
                Image(systemName: "plus")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(palette.primary))
            }
            .buttonStyle(.plain)
            .padding(14)
            .accessibilityLabel("Add \(recommendation.item.title) to library")
        case nil:
            EmptyView()
        }
    }

    private func card(_ recommendation: AccountRecommendation, sender: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            CoverImage(url: recommendation.item.cover, cornerRadius: 8)
                .frame(width: 62)
                .overlay {
                    if opening == recommendation.id {
                        ProgressView()
                            .padding(8)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    AccountAvatar(url: nil, name: sender, size: 18)
                    Text("\(sender) recommends")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Text(recommendation.item.title)
                    .font(.headline)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if !recommendation.note.isEmpty {
                    Text("“\(recommendation.note)”")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(10)
        .frame(width: 280, height: 113, alignment: .topLeading)
        .background(
            palette.card(dark: colorScheme == .dark),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay(alignment: .topTrailing) {
            Circle().fill(palette.primary).frame(width: 8, height: 8).padding(10)
        }
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the title")
    }

    private func open(_ recommendation: AccountRecommendation) {
        guard opening == nil else { return }
        opening = recommendation.id
        Task {
            defer { opening = nil }
            if let route = await RecommendedTitleOpener.route(
                for: recommendation.item,
                kind: recommendation.kind,
                app: app
            ) {
                navigate(route)
            }
            await app.account.markSeen(recommendation)
        }
    }
}
