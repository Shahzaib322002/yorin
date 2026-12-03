import SwiftUI

/// Under a feed read: reaction chips with counts and the comment count (README v6 §3). On your
/// own reads only the emoji someone used show, and they aren't tappable.
struct FeedSocialBar: View {
    let row: FeedRow

    @Environment(\.palette) private var palette
    @State private var showingComments = false
    private var social: ArenaSocialStore {
        .shared
    }

    var body: some View {
        if let ref = row.ref {
            let reactions = social.reactions[ref] ?? []
            let mine = reactions.first { $0.reactorID == social.me }?.emoji
            let own = ref.owner == social.me
            let commentCount = social.comments[ref]?.count ?? 0
            HStack(spacing: 6) {
                ForEach(ArenaSocialStore.counts(reactions), id: \.emoji) { item in
                    if !own || item.number > 0 {
                        chip(item.emoji, count: item.number, selected: mine == item.emoji, enabled: !own) {
                            Task { await social.toggle(item.emoji, on: ref) }
                        }
                    }
                }
                Spacer(minLength: 0)
                Button {
                    showingComments = true
                } label: {
                    Label("\(commentCount)", systemImage: "bubble.left.fill")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.secondary.opacity(0.12)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(commentCount == 1 ? "1 comment" : "\(commentCount) comments")
            }
            .sheet(isPresented: $showingComments) {
                NavigationStack { FeedCommentsSheet(row: row, ref: ref) }
                    .presentationDetents([.medium, .large])
            }
        }
    }

    private func chip(
        _ emoji: String,
        count: Int,
        selected: Bool,
        enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Text(emoji).font(.caption)
                if count > 0 {
                    Text("\(count)").font(.caption2.weight(.bold).monospacedDigit())
                }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(Capsule().fill(selected ? palette.primary.opacity(0.25) : Color.secondary.opacity(0.1)))
            .overlay(Capsule().strokeBorder(selected ? palette.primary : .clear, lineWidth: 1.2))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel("\(emoji) \(count)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The comments on one read, who reacted, and a field to add one.
struct FeedCommentsSheet: View {
    let row: FeedRow
    let ref: ReadRef

    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    @State private var draft = ""
    @State private var sending = false
    private var social: ArenaSocialStore {
        .shared
    }

    var body: some View {
        let comments = social.comments[ref] ?? []
        let reactions = social.reactions[ref] ?? []
        List {
            Section {
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.seriesTitle).font(.headline)
                    Text("\(name(row.userID)) read \(LeagueFeedCard.chapterText(row))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if !reactions.isEmpty {
                    Text(reactions.map { "\($0.emoji) \(name($0.reactorID))" }.joined(separator: "  "))
                        .font(.subheadline)
                }
            }
            Section("Comments") {
                if comments.isEmpty {
                    Text("No comments yet — say something!").foregroundStyle(.secondary)
                }
                ForEach(comments) { comment in
                    commentRow(comment)
                        .swipeActions {
                            if comment.authorID == social.me {
                                Button("Delete", role: .destructive) {
                                    Task { await social.delete(comment) }
                                }
                            }
                        }
                }
            }
        }
        .safeAreaInset(edge: .bottom) { composer }
        .navigationTitle("Comments")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Done") { dismiss() }
            }
        }
        .alert("Arena", isPresented: Binding(
            get: { social.errorMessage != nil },
            set: {
                if !$0 {
                    social.errorMessage = nil
                }
            }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(social.errorMessage ?? "")
        }
    }

    private func commentRow(_ comment: FeedComment) -> some View {
        let player = FriendsStore.shared.arena?.player(comment.authorID)
        return HStack(alignment: .top, spacing: 10) {
            FriendsAvatar(name: player?.name ?? "?", url: player?.avatarURL, size: 30, color: palette.primary)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(name(comment.authorID)).font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(comment.createdAt.formatted(.relative(presentation: .named)))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(comment.body).font(.subheadline)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var composer: some View {
        HStack(spacing: 8) {
            TextField("Add a comment", text: $draft, axis: .vertical)
                .lineLimit(1 ... 4)
                .textFieldStyle(.roundedBorder)
                .onChange(of: draft) { _, text in
                    if text.count > FeedComment.maxLength {
                        draft = String(text.prefix(FeedComment.maxLength))
                    }
                }
            Text("\(draft.count)/\(FeedComment.maxLength)")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
            Button("Send") {
                sending = true
                Task {
                    if await social.addComment(draft, on: ref) {
                        draft = ""
                    }
                    sending = false
                }
            }
            .buttonStyle(.borderedProminent)
            .foregroundStyle(palette.onPrimary)
            .disabled(sending || FeedComment.validBody(draft) == nil)
        }
        .padding(12)
        .background(.bar)
    }

    private func name(_ id: String) -> String {
        id == social.me ? "You" : FriendsStore.shared.arena?.player(id)?.name ?? "Someone"
    }
}
