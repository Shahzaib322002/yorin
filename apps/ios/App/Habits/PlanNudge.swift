import MangaData
import SwiftUI

/// The end-of-chapter nudge (`docs/reading-plan.md`, Behaviour 4): a series that reached its count today says so,
/// offers
/// the next series in the plan, and lets you keep reading (no PIN, just a tap).
struct PlanNudge: Equatable {
    let series: SeriesKey
    let title: String
    /// Chapters of this series read today.
    let done: Int
    let today: String
    let next: PlanRow?
}

extension HabitPlan {
    /// The nudge for the series `manga`, or nil: not in the plan, still short of its count, already told to keep
    /// reading, or in number mode.
    func nudge(for manga: MangaRecord?) -> PlanNudge? {
        guard let manga, HabitSettings.shared.queueMode else { return nil }
        let key = SeriesKey(manga)
        guard let row = row(for: key), row.finished, !keptReading.contains(key) else { return nil }
        return PlanNudge(
            series: key,
            title: manga.displayTitle,
            done: row.done,
            today: todayText,
            next: nextRow(after: key)
        )
    }
}

extension HabitPlan {
    /// What a finished chapter leads to in the reader: the plan worked out again, the "Chapter 7 today" note (with the
    /// goal on) and the nudge when this series reached its count.
    func afterFinishing(
        app: AppModel,
        manga: MangaRecord?,
        wantsToast: Bool
    ) async -> (toast: String?, nudge: PlanNudge?) {
        let habits = HabitSettings.shared
        await refresh(app: app)
        var text: String?
        // With the goal off nothing about habits shows, the count in the reader included.
        if wantsToast, habits.goalEnabled, habits.readerToast {
            if habits.queueMode {
                text = HabitSummary.toastText(today: done, goal: target)
            } else {
                let summary = HabitStore.shared.summary()
                text = HabitSummary.toastText(today: summary.today, goal: summary.goal)
            }
        }
        return (text, nudge(for: manga))
    }
}

/// The card over the bottom of the reader.
struct PlanNudgeCard: View {
    let model: ReaderModel

    @Environment(AppModel.self) private var app
    @Environment(\.navigate) private var navigate
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let nudge = model.nudge {
            card(nudge)
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private func card(_ nudge: PlanNudge) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("CHAPTER DONE")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.white.opacity(0.55))
                .accessibilityHidden(true)
            HStack(alignment: .firstTextBaseline) {
                Text("That's \(nudge.done) of \(nudge.title) today")
                    .font(.title3.weight(.bold))
                Spacer(minLength: 8)
                Text("Today \(nudge.today)").font(.subheadline.monospacedDigit()).foregroundStyle(.white.opacity(0.7))
            }
            nextButton(nudge)
            Button {
                HabitPlan.shared.keepReading(nudge.series)
                withAnimation(.snappy) { model.nudge = nil }
            } label: {
                Text("Keep reading \(nudge.title)")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.bordered)
            .tint(.white)
            .accessibilityIdentifier("nudge-keep")
            Text("Extra chapters still count for history, not for today's plan.")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.55))
        }
        .foregroundStyle(.white)
        .padding(16)
        .frame(maxWidth: 520)
        .background(.black.opacity(0.88), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.white.opacity(0.12)) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("plan-nudge")
    }

    @ViewBuilder
    private func nextButton(_ nudge: PlanNudge) -> some View {
        if let next = nudge.next, let chapterID = next.nextChapterID, let mangaID = next.manga.id {
            Button {
                model.nudge = nil
                dismiss()
                navigate(.reader(mangaID: mangaID, chapterID: chapterID))
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text("NEXT IN YOUR PLAN").font(.caption2.weight(.bold)).foregroundStyle(.orange)
                    Text(next.manga.displayTitle).font(.headline)
                    Text("\(next.target - next.done) of \(next.target) left today")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.7))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                "Next in your plan: \(next.manga.displayTitle), \(next.target - next.done) left today"
            )
            .accessibilityIdentifier("nudge-next")
        }
    }
}
