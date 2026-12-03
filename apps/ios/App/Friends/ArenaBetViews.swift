import SwiftUI

extension ArenaSnapshot {
    /// Everyone's bets on one challenge, yours first.
    func bets(on challenge: Int) -> [Bet] {
        inputs.value.bets.filter { $0.challengeID == challenge }.sorted { lhs, _ in lhs.userID == me }
    }
}

/// Under a running weekly challenge's card: your bet, or the chance to place one, and the
/// others' bets (README v6 §5).
struct ArenaBetPanel: View {
    let arena: ArenaSnapshot
    let challenge: Challenge

    @State private var placing = false

    var body: some View {
        let bets = arena.bets(on: challenge.id)
        let mine = bets.first { $0.userID == arena.me }
        let open = ArenaBets.isOpen(challenge, now: arena.now)
        if mine != nil || open || !bets.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                if mine == nil, open {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("🎲 Bet on yourself").font(.subheadline.weight(.heavy))
                            HStack(spacing: 4) {
                                Text("Closes in")
                                CountdownText(target: ArenaBets.closesAt(challenge), suffix: "")
                            }
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.75))
                        }
                        Spacer()
                        Button("Place bet") { placing = true }
                            .buttonStyle(.borderedProminent)
                            .tint(Color(hex: ArenaXP.colorHex))
                    }
                }
                ForEach(bets, id: \.userID) { bet in
                    Text(ArenaBets.line(bet, challenge: challenge, me: arena.me, name: name(bet.userID)))
                        .font(bet.userID == arena.me ? .subheadline.weight(.heavy) : .caption.weight(.semibold))
                }
            }
            .foregroundStyle(.white)
            .padding(14)
            .background(
                LinearGradient(
                    colors: [Color(hex: 0x3B2470), Color(hex: 0x1C1336)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
            .sheet(isPresented: $placing) {
                NavigationStack { BetSheet(challenge: challenge) }
                    .presentationDetents([.medium])
            }
        }
    }

    private func name(_ id: String) -> String {
        arena.player(id)?.name ?? "Someone"
    }
}

/// Pick a stake (10–100 XP) and place the bet.
private struct BetSheet: View {
    let challenge: Challenge

    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    @State private var stake = ArenaBets.defaultStake
    private var social: ArenaSocialStore {
        .shared
    }

    var body: some View {
        VStack(spacing: 18) {
            Text("🎲").font(.system(size: 54))
            Text("Bet you'll win \(challenge.title)")
                .font(.title3.weight(.heavy))
                .multilineTextAlignment(.center)
            Text("Win (or share first place) and you get the stake as XP. Lose and it's taken off. One bet per week.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Picker("Stake", selection: $stake) {
                ForEach(ArenaBets.stakes, id: \.self) { value in
                    Text("\(value)").tag(value)
                }
            }
            .pickerStyle(.wheel)
            .frame(height: 110)
            Text("\(stake) XP").font(.system(.title, design: .rounded).weight(.black))
                .foregroundStyle(Color(hex: ArenaXP.colorHex))
            Button {
                Task {
                    if await social.placeBet(challenge: challenge, stake: stake) {
                        dismiss()
                    }
                }
            } label: {
                Text(social.placingBet ? "Placing…" : "Place bet").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .foregroundStyle(palette.onPrimary)
            .disabled(social.placingBet)
            if let error = social.errorMessage {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        }
        .padding(20)
        .navigationTitle("Place a bet")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
        }
        .onDisappear { social.errorMessage = nil }
    }
}

/// Settled bets under the XP chart (the XP history), newest first.
struct BetHistory: View {
    let bets: [ArenaBets.Settled]

    var body: some View {
        if !bets.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Bets").font(.subheadline.weight(.bold))
                ForEach(bets) { item in
                    HStack {
                        Text("🎲 \(item.challenge.emoji) \(item.challenge.title)").font(.subheadline).lineLimit(1)
                        Spacer()
                        Text(item.xp >= 0 ? "+\(item.xp) XP" : "−\(-item.xp) XP")
                            .font(.subheadline.weight(.heavy).monospacedDigit())
                            .foregroundStyle(Color(hex: item.xp >= 0 ? 0x34C759 : 0xFF6B6B))
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.top, 8)
        }
    }
}
