import SwiftUI

/// The card at the top of Recents: the reading streak, chapters and time read over the last
/// seven days, and a bar per day. Numbers count up and bars grow in when it appears, unless
/// Reduce Motion is on.
struct ReadingStatsCard: View {
    let activity: ReadingActivity
    let open: () -> Void
    /// Opens the reading recaps, from a strip under the figures; no strip without it.
    var openRecaps: (() -> Void)?

    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// False until the entrance animation runs; values show as zero meanwhile.
    @State private var revealed = false

    private var shown: ReadingActivity {
        revealed ? activity : ReadingActivity()
    }

    var body: some View {
        let card = palette.card(dark: colorScheme == .dark)
        let accent = palette.readableAccent(on: card)
        let large = dynamicTypeSize.isAccessibilitySize
        VStack(spacing: 0) {
            Button(action: open) {
                figures(accent: accent, large: large)
            }
            .buttonStyle(PressableStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Reading stats")
            .accessibilityValue(accessibilityText)
            .accessibilityHint("Opens statistics")
            .accessibilityAddTraits(.isButton)
            if let openRecaps {
                Divider().overlay(palette.onSurface.opacity(0.08)).padding(.horizontal, 14)
                Button(action: openRecaps) {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                        Text("Weekly & monthly recaps")
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(.tertiary)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("recaps-entry")
            }
        }
        .background(card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .animation(reduceMotion ? nil : .snappy, value: activity)
        .scaleEffect(revealed || reduceMotion ? 1 : 0.96)
        .opacity(revealed || reduceMotion ? 1 : 0)
        .onAppear(perform: reveal)
    }

    private func figures(accent: Color, large: Bool) -> some View {
        // Stacked at accessibility text sizes, where the row has no room for the figures.
        AdaptiveStack(spacing: 14) {
            streak
            if !large {
                Divider().frame(height: 52).overlay(palette.onSurface.opacity(0.08))
            }
            VStack(alignment: .leading, spacing: 6) {
                figure(shown.chapters, unit: activity.chapters == 1 ? "chapter" : "chapters")
                HStack(spacing: 4) {
                    Image(systemName: "clock").font(.caption2.weight(.semibold))
                    Text(revealed ? StatsView.duration(activity.timeRead) : "0m")
                        .contentTransition(reduceMotion ? .identity : .numericText())
                }
                .font(.caption.weight(.medium).monospacedDigit())
                .foregroundStyle(.secondary)
                Text("Last 7 days")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if !large {
                Spacer(minLength: 4)
            }
            bars(accent: accent)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var streak: some View {
        let lit = activity.streak > 0
        let flame = lit && activity.readToday ? Color.orange : Color.secondary
        return VStack(spacing: 2) {
            Image(systemName: lit ? "flame.fill" : "flame")
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(flame.gradient)
                .symbolEffect(.bounce, value: revealed && lit && !reduceMotion)
            Text("\(shown.streak)")
                .font(.title2.weight(.bold).monospacedDigit())
                .contentTransition(reduceMotion ? .identity : .numericText(value: Double(shown.streak)))
            Text(activity.streak == 1 ? "day" : "days")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .frame(minWidth: 52)
    }

    private func figure(_ value: Int, unit: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text("\(value)")
                .font(.title3.weight(.bold).monospacedDigit())
                .contentTransition(reduceMotion ? .identity : .numericText(value: Double(value)))
            Text(unit).font(.subheadline).foregroundStyle(.secondary)
        }
    }

    private func bars(accent: Color) -> some View {
        let maximum = Double(activity.maxPerDay)
        let initials = Calendar.current.veryShortStandaloneWeekdaySymbols
        // A small chart: its day letters grow with the text size only up to a point.
        return HStack(alignment: .bottom, spacing: 5) {
            ForEach(Array(activity.days.enumerated()), id: \.element.id) { index, day in
                let isToday = index == activity.days.count - 1
                let fraction = revealed ? Double(day.chapters) / maximum : 0
                VStack(spacing: 4) {
                    Capsule()
                        .fill(day.chapters > 0 ? accent.opacity(isToday ? 1 : 0.6) : palette.onSurface.opacity(0.1))
                        .frame(width: 8, height: max(6, 44 * fraction))
                        .frame(height: 44, alignment: .bottom)
                        .animation(
                            reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.7)
                                .delay(0.05 * Double(index)),
                            value: revealed
                        )
                    let weekday = Calendar.current.component(.weekday, from: day.date) - 1
                    Text(initials.indices.contains(weekday) ? initials[weekday] : "")
                        .font(.caption2.weight(isToday ? .bold : .medium))
                        .foregroundStyle(isToday ? Color.primary : Color.secondary)
                }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private func reveal() {
        guard !revealed else { return }
        if reduceMotion {
            revealed = true
        } else {
            withAnimation(.spring(response: 0.55, dampingFraction: 0.8).delay(0.1)) { revealed = true }
        }
    }

    private var accessibilityText: String {
        let streakText = activity.streak == 1 ? "1 day streak" : "\(activity.streak) day streak"
        let chaptersText = activity.chapters == 1 ? "1 chapter" : "\(activity.chapters) chapters"
        return "\(streakText). \(chaptersText) and \(StatsView.duration(activity.timeRead)) read in the last 7 days."
    }
}
