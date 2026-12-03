import SwiftUI

/// The Reading Arena: your season and level, today's duel, challenges, quests, the period
/// boards, head to head, titles, the trophy cabinet, achievements, genres, top series and the
/// activity feed.
struct ArenaView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.navigate) private var navigate
    @Environment(\.scenePhase) private var scenePhase
    @State private var appeared = false
    private var store: FriendsStore {
        .shared
    }

    var body: some View {
        content
            .themedBackground()
            .navigationTitle("Reading Arena")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .sheet(item: Binding(get: { store.viewedPlayer }, set: { store.viewedPlayer = $0 })) { ref in
                NavigationStack { ArenaPlayerProfile(playerID: ref.id) }.formSheetSizing()
            }
            .overlay { ArenaCelebrationOverlay() }
            .alert("Arena", isPresented: Binding(
                get: { store.errorMessage != nil && store.arena == nil },
                set: {
                    if !$0 {
                        store.errorMessage = nil
                    }
                }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(store.errorMessage ?? "")
            }
            .onAppear { store.arenaOnScreen = true }
            .task {
                // Arena alerts are local notifications: ask once, in context.
                if ArenaAlertSettings.overtake() || ArenaAlertSettings.social() {
                    await LibraryUpdater.requestNotificationPermission()
                }
            }
            .onDisappear { store.arenaOnScreen = false }
            .task {
                await store.start()
                guard store.isPlaying else { return }
                await store.loadArena()
                await SuggestionsStore.shared.load(app: app)
                await store.syncReads(app: app)
                #if DEBUG
                    if ProcessInfo.processInfo.arguments.contains("-friends-celebrate") {
                        store.debugCelebrate()
                    }
                    if let id = UserDefaults.standard.string(forKey: "friends-profile") {
                        store.showPlayer(id)
                    }
                    await debugOpenCards()
                #endif
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    CardStore.shared.resumeWatching()
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch store.phase {
        case .notConfigured:
            LeagueNotConfiguredView()
        case .loading:
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case .needsRegistration:
            LeagueRegisterView()
        case let .failed(message):
            ContentUnavailableView {
                Label("Can't reach the Arena", systemImage: "wifi.exclamationmark")
            } description: {
                Text(message)
            } actions: {
                Button("Try again") { Task { await store.retry() } }
                    .buttonStyle(.borderedProminent)
                    .foregroundStyle(palette.onPrimary)
            }
        case .ready:
            if let arena = store.arena {
                page(arena)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func page(_ arena: ArenaSnapshot) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Group {
                    ArenaHeroHeader(arena: arena)
                    ArenaDuelPanel(arena: arena)
                    ArenaTodayCard(arena: arena)
                    ArenaRecapCard(arena: arena)
                    ArenaChallengesSection(arena: arena)
                    ArenaRacesSection(arena: arena)
                    ArenaQuestsCard(arena: arena)
                    ArenaCardsSection()
                }
                .modifier(Entrance(appeared: appeared))
                boards
                GenreWarsCard(arena: arena)
                if let snapshot = store.snapshot {
                    HeadToHeadCard(snapshot: snapshot)
                    LeagueTitlesCard(snapshot: snapshot)
                    ArenaCabinetCard(arena: arena, snapshot: snapshot)
                }
                ArenaAchievementsCard(achievements: SuggestionRules.withTasteMaker(
                    arena.achievements,
                    accepted: SuggestionsStore.shared.accepted(by: arena.me)
                ))
                if let snapshot = store.snapshot {
                    TopSeriesCard(snapshot: snapshot)
                    LeagueChartCard(snapshot: snapshot)
                    LeagueFeedCard(snapshot: snapshot)
                }
                ArenaSuggestionsCard()
                footer(arena)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(Self.debugAnchor)
        .refreshable {
            Haptics.play(.press)
            await store.refresh(app: app)
            await CardStore.shared.load(force: true)
            await SuggestionsStore.shared.load(app: app, force: true)
        }
        .onAppear {
            withAnimation(reduceMotion ? nil : .spring(response: 0.6, dampingFraction: 0.8)) { appeared = true }
        }
    }

    private func footer(_ arena: ArenaSnapshot) -> some View {
        let updated = arena.now.formatted(date: .omitted, time: .shortened)
        return Text("Days end at midnight in \(arena.league.timezone). Updated \(updated).")
            .font(.caption2)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
    }

    private var boards: some View {
        VStack(alignment: .leading, spacing: 12) {
            ArenaSectionTitle("Leaderboards", systemImage: "list.number")
            LeaguePeriodPicker(selection: Binding(
                get: { store.period },
                set: { store.period = $0 }
            ))
            if let snapshot = store.snapshot {
                LeagueStandingBanner(snapshot: snapshot)
                if snapshot.board.count > 1 {
                    LeaguePodium(snapshot: snapshot)
                }
                LeagueBoardList(snapshot: snapshot)
            }
        }
        .animation(reduceMotion ? nil : .snappy, value: store.period)
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if store.phase == .ready, let profile = store.profile {
            ToolbarItem(placement: .topBarTrailing) {
                SuggestionsToolbarButton()
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    store.showPlayer(profile.id)
                } label: {
                    FriendsAvatar(name: profile.displayName, url: profile.avatarURL, size: 30, color: palette.primary)
                        .overlay(alignment: .bottomTrailing) {
                            if let mine = store.arena?.mine {
                                TierBadge(tier: mine.tier, size: 14, glow: false).offset(x: 3, y: 3)
                            }
                        }
                }
                .accessibilityLabel("Profile")
            }
        }
    }

    #if DEBUG
        /// DEBUG: `-cards-open album|card|<card id>` opens the card album, the featured demo card or
        /// a given one (`demo-card-1`: the S card edit).
        private func debugOpenCards() async {
            await CardStore.shared.load()
            switch UserDefaults.standard.string(forKey: "cards-open") {
            case "album": navigate(.cardAlbum)
            case "hub": navigate(.cardsHub)
            case "card":
                // The pager over the album's order, as a tap in the album opens it.
                let store = CardStore.shared
                if let featured = store.debugFeatured {
                    let ids = CardAlbum.collection(
                        store.album,
                        filter: CardAlbumFilter(),
                        sort: .newest,
                        zone: store.zone
                    ).flatMap { $0.cards.map(\.id) }
                    navigate(.cards(ids: ids, start: featured))
                }
            case let id? where id.hasPrefix("demo-card"): navigate(.card(id: id))
            default: break
            }
        }
    #endif

    /// DEBUG: `-friends-scroll-to <0…1>` starts the page scrolled, for screenshots.
    static var debugAnchor: UnitPoint {
        #if DEBUG
            if let value = UserDefaults.standard.object(forKey: "friends-scroll-to") as? String, let y = Double(value) {
                return UnitPoint(x: 0.5, y: y)
            }
        #endif
        return .top
    }
}

/// The game sections rise in on first appearance.
private struct Entrance: ViewModifier {
    let appeared: Bool

    func body(content: Content) -> some View {
        content
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared ? 0 : 18)
    }
}

/// A bold section title for the Arena's game sections.
struct ArenaSectionTitle: View {
    let title: String
    let systemImage: String
    var trailing: String?

    init(_ title: String, systemImage: String, trailing: String? = nil) {
        self.title = title
        self.systemImage = systemImage
        self.trailing = trailing
    }

    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: systemImage)
                .font(.subheadline.weight(.heavy))
                .foregroundStyle(palette.readableAccent(on: palette.background))
            Text(title.uppercased())
                .font(.system(.subheadline, design: .rounded).weight(.black))
                .kerning(1)
            Spacer(minLength: 4)
            if let trailing {
                Text(trailing).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 4)
        .accessibilityAddTraits(.isHeader)
    }
}
