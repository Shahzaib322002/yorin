import SwiftUI

/// After "Summon card": the summoning animation, then the reveal or a friendly error.
struct CardPullStage: View {
    let phase: CardPullPhase
    let retry: () -> Void
    let done: () -> Void

    var body: some View {
        switch phase {
        case .idle, .uploading, .summoning:
            CardSummoning(uploading: phase == .uploading)
        case let .revealed(card):
            CardRevealView(card: card, done: done)
        case let .failed(message):
            ContentUnavailableView {
                Label(
                    message.hasPrefix("Come back tomorrow") ? "Out of pulls" : "No card this time",
                    systemImage: message.hasPrefix("Come back tomorrow") ? "moon.zzz.fill" : "wand.and.rays"
                )
            } description: {
                Text(message)
            } actions: {
                if !message.hasPrefix("Come back tomorrow") {
                    Button("Try another crop", action: retry).buttonStyle(.borderedProminent)
                }
                Button("Close", action: done)
            }
            .foregroundStyle(.white)
            .onAppear { Haptics.play(.warning) }
        }
    }
}

/// The card back spinning slowly in a pulsing glow while the judge looks at the panel.
struct CardSummoning: View {
    let uploading: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 28) {
            TimelineView(.animation(paused: reduceMotion)) { context in
                let time = context.date.timeIntervalSinceReferenceDate
                CardBackView(glow: nil)
                    .frame(width: 210)
                    .rotation3DEffect(.degrees(reduceMotion ? 0 : sin(time * 1.4) * 18), axis: (x: 0, y: 1, z: 0))
                    .shadow(color: .purple.opacity(0.6 + 0.3 * sin(time * 3)), radius: 30)
                    .scaleEffect(reduceMotion ? 1 : 1 + 0.03 * sin(time * 2.2))
            }
            VStack(spacing: 6) {
                Text(uploading ? "Preparing the panel…" : "Summoning…")
                    .font(.system(.title2, design: .serif).weight(.bold))
                Text("The judge is studying your panel")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.7))
            }
            .foregroundStyle(.white)
            ProgressView().tint(.white)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// The pack's card back, optionally glowing in a grade's colour.
struct CardBackView: View {
    let glow: CardGrade?

    var body: some View {
        let pack = CardPack.bundled
        ZStack {
            if let glow, let image = pack?.image(pack?.manifest.grade(glow)?.glow) {
                Image(decorative: image, scale: 1).resizable().scaleEffect(1.12)
            }
            // The v1.2 back without a card's title or number: grey until the grade glows.
            CardBackCanvas(content: CardBackContent(grade: glow ?? .common))
        }
        .aspectRatio(5.0 / 7.0, contentMode: .fit)
        .accessibilityLabel("Card back")
    }
}

/// The reveal: the back glows in the grade's colour, flips, and the card lands with haptics
/// (and confetti from Legendary up). R+ cards then show the custom frame being forged.
struct CardRevealView: View {
    let card: ShioriCard
    let done: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var flipped = false
    @State private var glowing = false
    @State private var rollingGrade: CardGrade?
    @State private var rankLanded = false
    @State private var confetti: UUID?
    @State private var images = CardImages()
    private var store: CardStore {
        .shared
    }

    var body: some View {
        VStack(spacing: 18) {
            ZStack {
                if flipped {
                    CardForgingFrame(card: card, images: images)
                        .transition(.asymmetric(
                            insertion: .scale(scale: 0.9).combined(with: .opacity),
                            removal: .opacity
                        ))
                } else {
                    CardBackView(glow: glowing ? card.grade : nil)
                        .scaleEffect(glowing ? 1.04 : 0.9)
                        .overlay {
                            if let rollingGrade {
                                RankRouletteView(grade: rollingGrade, landed: rankLanded)
                                    .transition(.scale.combined(with: .opacity))
                            }
                        }
                }
            }
            .padding(.horizontal, 32)
            .overlay { ConfettiView(trigger: confetti) }
            if flipped {
                VStack(spacing: 4) {
                    Text(card.grade.label.uppercased())
                        .font(.system(.headline, design: .rounded).weight(.black))
                        .kerning(2)
                        .foregroundStyle(CardStyle.color(card.grade))
                    Text(card.cardName).font(.system(.title3, design: .serif).weight(.bold)).foregroundStyle(.white)
                    Text("Pulled today \(store.pulledToday[store.me ?? ""] ?? 0)/\(CardRules.dailyLimit)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.6))
                }
                .transition(.opacity)
                Button("Done", action: done).buttonStyle(.borderedProminent).controlSize(.large)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            images = await store.images(for: card, animated: true)
            await play()
        }
        .onChange(of: store.card(card.id)?.frameStatus) {
            Task {
                if let fresh = store.card(card.id) {
                    images = await store.images(for: fresh, animated: true)
                }
            }
        }
    }

    /// The reveal. The card (and its rank) came back from the server before this starts; the
    /// roulette only builds up to it. Runs in the view's task, so leaving the screen stops it.
    private func play() async {
        withAnimation(.easeInOut(duration: reduceMotion ? 0.1 : 0.9)) { glowing = true }
        Haptics.play(.press)
        do {
            if reduceMotion {
                rollingGrade = card.grade
                rankLanded = true
                try await Task.sleep(for: .milliseconds(700))
            } else {
                let ticks = RankRoulette.ticks(landingOn: card.grade)
                let delays = RankRoulette.delays(count: ticks.count)
                for (index, grade) in ticks.enumerated() {
                    let last = index == ticks.count - 1
                    withAnimation(last ? .spring(response: 0.42, dampingFraction: 0.62) : .snappy(duration: 0.08)) {
                        rollingGrade = grade
                        rankLanded = last
                    }
                    Haptics.play(last ? .success : .selection)
                    try await Task.sleep(for: .milliseconds(last ? 650 : delays[index]))
                }
            }
        } catch {
            return
        }
        withAnimation(.spring(response: 0.55, dampingFraction: 0.72)) { flipped = true }
        Haptics.play(.success)
        if card.grade.celebrates {
            confetti = UUID()
        }
    }
}

/// A presentation-only roulette. The server has already chosen the deterministic rank; this spins
/// through every display rank, slows down, and lands on that result before the card flips.
private struct RankRouletteView: View {
    let grade: CardGrade
    let landed: Bool

    var body: some View {
        TimelineView(.animation) { context in
            let turn = context.date.timeIntervalSinceReferenceDate * (landed ? 0.25 : 1.8)
            ZStack {
                Circle()
                    .stroke(.white.opacity(0.14), lineWidth: 2)
                Circle()
                    .trim(from: 0.04, to: 0.72)
                    .stroke(
                        AngularGradient(
                            colors: [.clear, CardStyle.color(grade), .white, CardStyle.color(grade), .clear],
                            center: .center
                        ),
                        style: StrokeStyle(lineWidth: landed ? 9 : 6, lineCap: .round)
                    )
                    .rotationEffect(.degrees(turn * 180))
                    .shadow(color: CardStyle.color(grade).opacity(0.9), radius: landed ? 20 : 10)
                VStack(spacing: 2) {
                    Text(grade.rank)
                        .font(.system(size: landed ? 58 : 48, weight: .black, design: .rounded))
                        .contentTransition(.numericText())
                    Text(landed ? "RANK LOCKED" : "CALCULATING RANK")
                        .font(.caption2.weight(.black))
                        .kerning(1.4)
                        .opacity(0.75)
                }
                .foregroundStyle(.white)
            }
            .frame(width: 150, height: 150)
            .scaleEffect(landed ? 1.12 : 1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(landed ? "Rank \(grade.rank)" : "Calculating rank")
    }
}

/// A card that may still be getting its custom frame: a shimmer over the frame with
/// "✨ Forging a custom frame…" while pending, then a cross-fade and a burst when it lands.
struct CardForgingFrame: View {
    let card: ShioriCard
    let images: CardImages
    var animated = true
    var draggable = true
    var showsLoading = true
    /// The album thumbnail to show until the card is drawn (the carousel).
    var placeholder: ShioriCard?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var burst: UUID?
    private var store: CardStore {
        .shared
    }

    private var current: ShioriCard {
        store.card(card.id) ?? card
    }

    var body: some View {
        VStack(spacing: 10) {
            CardLiveView(
                face: CardFace(card: current, zone: store.zone),
                images: images,
                animated: animated,
                draggable: draggable,
                showsLoading: showsLoading,
                placeholder: placeholder
            )
            .id(images.customFrame == nil ? "pack" : "custom")
            .transition(.opacity)
            .animation(.easeInOut(duration: 0.8), value: images.customFrame == nil)
            .overlay {
                if current.frameStatus == .pending, !reduceMotion {
                    ForgingShimmer().allowsHitTesting(false)
                }
            }
            .overlay { ConfettiView(trigger: burst) }
            if current.frameStatus == .pending {
                Label("✨ Forging a custom frame…", systemImage: "hammer.fill")
                    .labelStyle(.titleOnly)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.85))
            }
        }
        .onChange(of: store.forged.contains(card.id)) { _, landed in
            if landed {
                burst = UUID()
            }
        }
    }
}

/// A bright band sweeping along the frame: the edge band where the custom frame will go
/// (the 36 px frame plus ~60 px into the art, CARD_SPEC §12).
private struct ForgingShimmer: View {
    var body: some View {
        TimelineView(.animation) { context in
            GeometryReader { proxy in
                let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.2) / 2.2
                LinearGradient(
                    colors: [.clear, .white.opacity(0.45), .clear],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: proxy.size.width * 0.5)
                .rotationEffect(.degrees(20))
                .offset(x: (phase * 2 - 0.5) * proxy.size.width)
            }
        }
        .blendMode(.plusLighter)
        .mask {
            GeometryReader { proxy in
                let scale = CardSpec.scale(forWidth: proxy.size.width)
                RoundedRectangle(cornerRadius: CardSpec.cornerRadius(width: proxy.size.width), style: .continuous)
                    .strokeBorder(.white, lineWidth: 96 * scale)
            }
        }
    }
}
