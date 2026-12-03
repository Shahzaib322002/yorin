import SwiftUI

/// The Library's Arena card: you against your rival today, the running challenge and today's
/// quests, on the Arena's lobby panel. Tap for the Arena. Shown while you're registered.
struct ArenaLibraryCard: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @State private var width: CGFloat = 400
    private var store: FriendsStore {
        .shared
    }

    var body: some View {
        Group {
            if store.isPlaying, let arena = store.arena {
                NavigationLink(value: Route.arena) {
                    card(arena)
                }
                .buttonStyle(PressableStyle())
                .overlay(alignment: .bottom) {
                    // Its own link, so it sits on the card without being part of the card's.
                    if suggestions > 0 {
                        SuggestionsChip(count: suggestions).padding(.bottom, 12)
                    }
                }
                .padding(.horizontal, 16)
                .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
            }
        }
        .animation(.snappy, value: store.arena == nil)
        .task {
            await store.start()
            await store.loadArena()
            await SuggestionsStore.shared.load(app: app)
        }
    }

    private var suggestions: Int {
        SuggestionsStore.shared.badge
    }

    private func card(_ arena: ArenaSnapshot) -> some View {
        let compact = width < 350
        let left = arena.color(for: arena.me, palette: palette)
        let right = arena.rivalry.map { arena.color(for: $0.rival, palette: palette) } ?? .orange
        return VStack(spacing: 10) {
            header(arena)
            ArenaFaceOff(arena: arena, avatarSize: compact ? 38 : 44, compact: true)
            ArenaTugOfWar(arena: arena, height: 10, compactHeadline: true)
            if let active = arena.active.first {
                ArenaChallengeChip(arena: arena, standing: active)
            }
            if !arena.quests.isEmpty {
                QuestPillRow(quests: arena.quests)
            }
            if suggestions > 0 {
                Color.clear.frame(height: SuggestionsChip.height)
            }
        }
        .padding(compact ? 12 : 14)
        .background(ArenaPanelBackground(left: left, right: right))
        .overlay {
            if !store.arenaOnScreen {
                ArenaCelebrationOverlay(fullScreen: false)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(arena.accessibilitySummary)
        .accessibilityHint("Opens the Arena")
        .accessibilityAddTraits(.isButton)
    }

    private func header(_ arena: ArenaSnapshot) -> some View {
        HStack(spacing: 6) {
            Text("⚔️").font(.footnote)
            Text("READING ARENA").font(.system(size: 12, weight: .black, design: .rounded)).kerning(1.2)
            Text("· \(arena.season.shortName.uppercased())")
                .font(.system(size: 10, weight: .heavy, design: .rounded))
                .kerning(0.8)
                .foregroundStyle(.white.opacity(0.55))
            Spacer(minLength: 4)
            if let place = arena.todayPlace {
                PlacePill(place: place)
            }
            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.white.opacity(0.5))
        }
        .foregroundStyle(.white)
    }
}

/// "#1 TODAY", gold when first.
struct PlacePill: View {
    let place: Int

    var body: some View {
        let first = place == 1
        Text("#\(place) TODAY")
            .font(.system(size: 10, weight: .black, design: .rounded).monospacedDigit())
            .kerning(0.5)
            .foregroundStyle(first ? .black : .white)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(first
                    ? AnyShapeStyle(ArenaTier.gold.gradient)
                    : AnyShapeStyle(.white.opacity(0.15))))
            .shimmer(active: first, duration: 2.8)
            .rollingNumber(Double(place))
    }
}

/// The trophy in the library toolbar, with today's place on it.
struct ArenaToolbarButton: View {
    @Environment(\.palette) private var palette
    private var store: FriendsStore {
        .shared
    }

    var body: some View {
        NavigationLink(value: Route.arena) {
            Image(systemName: "trophy")
                .overlay(alignment: .topTrailing) {
                    if store.isPlaying, let place = store.arena?.todayPlace {
                        Text("#\(place)")
                            .font(.system(size: 10, weight: .heavy, design: .rounded).monospacedDigit())
                            .foregroundStyle(place == 1 ? Color.black : palette.onPrimary)
                            .padding(.horizontal, 4)
                            .frame(minHeight: 15)
                            .background(place == 1 ? Color(hex: 0xF5C542) : palette.primary, in: Capsule())
                            .offset(x: 10, y: -7)
                            .contentTransition(.numericText(value: Double(place)))
                    }
                }
        }
        .accessibilityLabel("Reading Arena")
        .accessibilityValue(store.arena?.todayPlace.map { "Place \($0) today" } ?? "")
    }
}

/// Shows queued celebrations one at a time: a glowing banner with sparks (and confetti on the
/// Arena screen), a haptic, and a VoiceOver announcement. Each goes away by itself after 3.5 s,
/// or at once on a tap, a swipe, or leaving the screen; only the banner takes touches, so the
/// screen underneath keeps working.
struct ArenaCelebrationOverlay: View {
    var fullScreen = true

    static let visibleFor: Duration = .milliseconds(3500)

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var burst = 0
    private var store: FriendsStore {
        .shared
    }

    var body: some View {
        let current = store.celebrations.first
        ZStack(alignment: .top) {
            if fullScreen {
                ConfettiView(trigger: current?.id).ignoresSafeArea().allowsHitTesting(false)
            }
            if let current {
                banner(current)
                    .padding(.top, fullScreen ? 8 : 10)
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .scale(scale: 0.8))
                        .combined(with: .opacity))
                    .id(current.id)
            }
        }
        .animation(
            reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.5, dampingFraction: 0.7),
            value: current?.id
        )
    }

    private func banner(_ celebration: ArenaCelebration) -> some View {
        let accent: Color = switch celebration.kind {
        case let .tierUp(tier): tier.color
        case .levelUp: Color(hex: ArenaXP.colorHex)
        case .quest, .perfectDay: Color(hex: 0x34D399)
        case .challengeWon: Color(hex: 0xF5C542)
        case .tookLead: Color(hex: 0xFF7A3D)
        }
        return HStack(spacing: 10) {
            Text(celebration.emoji)
                .font(.system(size: 28))
                .background(ParticleBurst(trigger: burst, colors: [accent, .white, .yellow]).frame(
                    width: 140,
                    height: 140
                ))
            VStack(alignment: .leading, spacing: 1) {
                Text(celebration.title).font(.headline.weight(.heavy))
                Text(celebration.message).font(.caption.weight(.semibold)).opacity(0.85)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(Capsule().fill(LinearGradient(
            colors: [accent.blended(with: .black, ratio: 0.15), accent.blended(with: .black, ratio: 0.55)],
            startPoint: .leading,
            endPoint: .trailing
        )))
        .overlay(Capsule().strokeBorder(.white.opacity(0.4), lineWidth: 1))
        .shadow(color: accent.opacity(0.7), radius: 14)
        .contentShape(Capsule())
        .onTapGesture { store.dismissCelebration(celebration) }
        .gesture(DragGesture(minimumDistance: 12).onEnded { _ in store.dismissCelebration(celebration) })
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Dismiss") { store.dismissCelebration(celebration) }
        .task(id: celebration.id) {
            burst += 1
            Haptics.play(.success)
            AccessibilityNotification.Announcement("\(celebration.title) \(celebration.message)").post()
            // Cancelled when the screen goes away: then it is dismissed too, never shown again.
            try? await Task.sleep(for: Self.visibleFor)
            store.dismissCelebration(celebration)
        }
    }
}
