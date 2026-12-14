import MangaCore
import MangaData
import MediaCore
import SwiftUI
import YorinAccount

/// Friends on the Yorin account (both builds): add by code, requests, the list, recommendations sent to me, and the
/// activity feed.
struct AccountFriendsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.navigate) private var navigate
    @Environment(\.palette) private var palette
    @State private var tab = Tab.friends
    @State private var code = ""
    @State private var adding = false
    @State private var addResult: String?
    @State private var opening: String?
    @State private var filter = RecommendationFilter.all
    @State private var dismissed = DismissedRecommendations.load()
    @State private var marks = RecommendationLibrary()

    enum Tab: String, CaseIterable, Identifiable {
        case friends = "Friends"
        case inbox = "For you"
        case feed = "Activity"

        var id: Self {
            self
        }
    }

    private var account: AccountController {
        app.account
    }

    var body: some View {
        List {
            Section {
                Picker("Show", selection: $tab) {
                    ForEach(Tab.allCases) { tab in
                        Text(label(tab)).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
            switch tab {
            case .friends: friendsTab
            case .inbox: inboxTab
            case .feed: feedTab
            }
        }
        .themedBackground()
        .navigationTitle("Friends")
        .onChange(of: shownFilter) { _, shown in filter = shown }
        .refreshable { await account.refreshSocial() }
        .task { await account.refreshSocial() }
        .animation(.snappy, value: account.friends)
    }

    private func label(_ tab: Tab) -> String {
        switch tab {
        case .friends: account.incomingRequests > 0 ? "Friends (\(account.incomingRequests))" : "Friends"
        case .inbox: account.unseenRecommendations > 0 ? "For you (\(account.unseenRecommendations))" : "For you"
        case .feed: "Activity"
        }
    }

    // MARK: Friends

    @ViewBuilder
    private var friendsTab: some View {
        Section {
            if let mine = account.profile?.friendCode, !mine.isEmpty {
                HStack {
                    Text("Your code").foregroundStyle(.secondary)
                    Spacer()
                    FriendCodeChip(code: mine)
                }
            }
            HStack {
                TextField("Friend's code", text: $code)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .font(.body.monospaced())
                    .submitLabel(.send)
                    .onSubmit(add)
                Button {
                    add()
                } label: {
                    if adding {
                        ProgressView()
                    } else {
                        Text("Add").fontWeight(.semibold)
                    }
                }
                .disabled(code.filter { $0.isLetter || $0.isNumber }.count < 8 || adding)
            }
        } header: {
            Text("Add a friend")
        } footer: {
            if let addResult {
                Text(addResult)
            } else {
                Text("Swap codes with a friend. You see each other's recommendations, and activity if they share it.")
            }
        }
        .themedRows()

        let requests = account.friendRequests
        if !requests.isEmpty {
            Section("Requests") {
                ForEach(requests) { friend in
                    HStack(spacing: 12) {
                        AccountAvatar(url: friend.avatarURL.flatMap(URL.init(string:)), name: friend.displayName)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(friend.displayName.isEmpty ? "Someone" : friend.displayName)
                            Text(friend.incoming ? "Wants to be friends" : "Waiting for them")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if friend.incoming {
                            Button("Accept") { Task { await account.accept(friend) } }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                        }
                        Button {
                            Task { await account.remove(friend) }
                        } label: {
                            Image(systemName: "xmark")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .accessibilityLabel(friend.incoming ? "Decline" : "Cancel request")
                    }
                }
            }
            .themedRows()
        }

        Section {
            if account.acceptedFriends.isEmpty {
                Text("No friends yet.").foregroundStyle(.secondary)
            }
            ForEach(account.acceptedFriends) { friend in
                HStack(spacing: 12) {
                    AccountAvatar(url: friend.avatarURL.flatMap(URL.init(string:)), name: friend.displayName)
                    Text(friend.displayName.isEmpty ? "Friend" : friend.displayName)
                }
                .swipeActions {
                    Button("Remove", role: .destructive) { Task { await account.remove(friend) } }
                }
            }
        } header: {
            Text("Friends")
        }
        .themedRows()
    }

    private func add() {
        let cleaned = code.filter { $0.isLetter || $0.isNumber }
        guard cleaned.count >= 8, !adding else { return }
        adding = true
        Task {
            defer { adding = false }
            do {
                addResult = switch try await account.addFriend(code: cleaned) {
                case .requested: "Request sent. You're friends once they accept."
                case .accepted: "You're now friends."
                case .notFound: "No one has that code. Check it and try again."
                case .self: "That's your own code."
                }
                code = ""
            } catch {
                addResult = error.localizedDescription
            }
        }
    }

    // MARK: Inbox

    @ViewBuilder
    private var inboxTab: some View {
        let list = RecommendationList(account.inbox, filter: shownFilter, dismissed: dismissed)
        if list.counts[.all] == 0 {
            Section {
                ContentUnavailableView(
                    "No recommendations yet",
                    systemImage: "sparkles",
                    description: Text("When a friend recommends a title to you, it shows up here.")
                )
                .listRowBackground(Color.clear)
            }
        } else {
            Section {
                filterChips(list)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            if !list.new.isEmpty {
                Section {
                    ForEach(list.new) { recommendationRow($0) }
                } header: {
                    HStack {
                        Text("New · \(list.new.count)")
                        Spacer()
                        Text("Newest first").textCase(nil)
                    }
                }
                .themedRows()
            }
            if !list.earlier.isEmpty {
                Section {
                    ForEach(list.earlier) { recommendationRow($0) }
                } header: {
                    HStack {
                        Text("Earlier")
                        Spacer()
                        if !list.new.isEmpty {
                            markAllButton(list)
                        }
                    }
                }
                .themedRows()
            } else if !list.new.isEmpty {
                Section {
                    markAllButton(list)
                }
                .themedRows()
            }
        }
    }

    /// The chosen filter, or All once nothing is left under it.
    private var shownFilter: RecommendationFilter {
        let counts = RecommendationList(account.inbox, dismissed: dismissed).counts
        return filter == .all || (counts[filter] ?? 0) > 0 ? filter : .all
    }

    private func markAllButton(_ list: RecommendationList) -> some View {
        Button("Mark all as seen") {
            Haptics.play(.selection)
            Task { await account.markSeen(list.new) }
        }
        .font(.footnote.weight(.semibold))
        .textCase(nil)
    }

    private func filterChips(_ list: RecommendationList) -> some View {
        let current = shownFilter
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(list.filters) { item in
                    let selected = current == item
                    Button {
                        Haptics.play(.selection)
                        filter = item
                    } label: {
                        Text("\(item.title) \(list.counts[item] ?? 0)")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .foregroundStyle(selected ? Color.white : Color.primary)
                            .background(Capsule().fill(selected ? palette.primary : Color.primary.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
        }
    }

    private func recommendationRow(_ recommendation: AccountRecommendation) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Button {
                openRecommendation(recommendation)
            } label: {
                TitleRow(
                    item: recommendation.item,
                    kind: recommendation.kind,
                    headline: "From \(account.name(of: recommendation.sender))",
                    note: recommendation.note,
                    date: recommendation.createdAt,
                    unseen: !recommendation.seen,
                    loading: opening == recommendation.id
                )
            }
            .buttonStyle(.plain)
            RecommendationMark(recommendation: recommendation, library: marks) {
                openRecommendation(recommendation)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) {
                dismiss(recommendation)
            } label: {
                Label("Dismiss", systemImage: "xmark")
            }
        }
        .task(id: marksKey) { await marks.refresh([recommendation], app: app) }
    }

    private func openRecommendation(_ recommendation: AccountRecommendation) {
        open(recommendation.item, kind: recommendation.kind, id: recommendation.id)
        Task { await account.markSeen(recommendation) }
    }

    /// Hidden on this device (the backend has no delete) and marked seen, so it leaves the counts.
    private func dismiss(_ recommendation: AccountRecommendation) {
        Haptics.play(.toggle)
        DismissedRecommendations.add(recommendation.id)
        dismissed.insert(recommendation.id)
        Task { await account.markSeen(recommendation) }
    }

    /// Looked up again when the library changes or the list does.
    private var marksKey: String {
        "\(MediaModeStore.shared.libraryVersion)-\(account.inbox.count)"
    }

    // MARK: Feed

    private var feedTab: some View {
        Section {
            if account.feed.isEmpty {
                ContentUnavailableView(
                    "Nothing here yet",
                    systemImage: "person.2.wave.2",
                    description: Text("Friends who share their activity show what they add here.")
                )
                .listRowBackground(Color.clear)
            }
            ForEach(account.feed) { event in
                Button {
                    open(event.item, kind: nil, id: event.id)
                } label: {
                    TitleRow(
                        item: event.item,
                        kind: nil,
                        headline: "\(account.name(of: event.userID)) \(verb(event.kind))",
                        note: "",
                        date: event.createdAt,
                        unseen: false,
                        loading: opening == event.id
                    )
                }
                .buttonStyle(.plain)
            }
        } footer: {
            if account.profile?.shareActivity != true {
                Text("Turn on Share activity in Yorin account for friends to see yours.")
            }
        }
        .themedRows()
    }

    private func verb(_ kind: String) -> String {
        switch kind {
        case "finished": "finished"
        case "started": "started"
        case "rated": "rated"
        default: "added"
        }
    }

    // MARK: Opening

    private func open(_ item: SharedTitle, kind: String?, id: String) {
        opening = id
        Task {
            defer { opening = nil }
            if let route = await RecommendedTitleOpener.route(for: item, kind: kind, app: app) {
                navigate(route)
            }
        }
    }
}

/// A title with who sent it and the note.
private struct TitleRow: View {
    let item: SharedTitle
    let kind: String?
    let headline: String
    let note: String
    let date: Date?
    let unseen: Bool
    let loading: Bool
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            CoverImage(url: item.cover).frame(width: 52)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if unseen {
                        Circle().fill(palette.primary).frame(width: 7, height: 7)
                    }
                    Text(headline).font(.caption).foregroundStyle(.secondary)
                }
                Text(item.title).font(.headline).lineLimit(2)
                if !note.isEmpty {
                    Text("“\(note)”").font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
                }
                HStack(spacing: 6) {
                    if let kind {
                        Text(kindTitle(kind)).font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(palette.primary.opacity(0.14)))
                    }
                    if let date {
                        Text(date.formatted(.relative(presentation: .named))).font(.caption2).foregroundStyle(.tertiary)
                    }
                }
            }
            Spacer(minLength: 0)
            if loading {
                ProgressView()
            } else {
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func kindTitle(_ kind: String) -> String {
        switch kind {
        case "anime": "Anime"
        case "movie": "Movie"
        case "tv": "TV"
        case "book", "novel": "Book"
        default: "Manga"
        }
    }
}

/// Opening a recommended title (`contracts/fixtures/sync/README.md`, "Opening a recommended title"): its own
/// source when that is installed, else by external id or title (AniList for anime, Cinemeta for movies and TV, the
/// search screen for manga).
@MainActor
enum RecommendedTitleOpener {
    static func route(for item: SharedTitle, kind: String?, app: AppModel) async -> Route? {
        let parsed = CloudKeys.parseItem(item.itemKey)
        let source = item.sourceID ?? parsed?.source
        let url = item.url ?? parsed?.url
        if item.isManga || kind == "manga" {
            if let source, let url, app.sources.contains(where: { $0.id == source }),
               let manga = try? await app.database.networkToLocalManga(
                   SManga(url: url, title: item.title, thumbnailURL: item.cover),
                   source: source
               ),
               let id = manga.id {
                return .manga(id: id)
            }
            return .globalSearch(query: item.title)
        }
        let mediaKind: MediaKind = switch kind {
        case "movie": .movie
        case "tv": .tv
        default: .anime
        }
        if let source, let url {
            await app.media.start()
            let installed = await app.media.manager.installedSources().contains { $0.id == source }
            if installed || source == MediaRecord.stremioSourceID {
                return .mediaDetail(MediaTarget(
                    sourceID: source,
                    url: url,
                    title: item.title,
                    coverURL: item.cover,
                    kind: mediaKind
                ))
            }
        }
        switch mediaKind {
        case .movie, .tv:
            if let imdb = item.externalIDs["imdb"], !imdb.isEmpty {
                return .mediaDetail(MediaTarget(
                    sourceID: MediaRecord.stremioSourceID,
                    url: StremioLibrary.entryURL(type: mediaKind == .movie ? "movie" : "series", id: imdb),
                    title: item.title,
                    coverURL: item.cover,
                    kind: mediaKind
                ))
            }
        default:
            if let anilist = item.externalIDs["anilist"].flatMap(Int64.init) {
                return .mediaAniList(id: anilist, title: item.title, cover: item.cover)
            }
        }
        return .globalSearch(query: item.title)
    }
}
