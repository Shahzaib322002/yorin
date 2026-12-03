import Foundation
import Observation
import SwiftUI
import UIKit

/// The reader's sleep timer, as plain state: off, or set for some minutes with a deadline; once
/// the deadline passes it fires once, until the reader says it is still reading (which starts the
/// same timer again) or turns it off.
struct SleepTimerState: Equatable {
    /// The quick settings' choices, in minutes; 0 is off.
    static let choices = [0, 15, 30, 45, 60]
    /// "Stop after this chapter": fires when the chapter's end is reached, not on a clock.
    static let chapterEnd = -1

    private(set) var minutes = 0
    private(set) var deadline: Date?
    /// Fired and waiting for the reader ("Still reading?").
    private(set) var fired = false

    var isOn: Bool {
        minutes != 0
    }

    var untilChapterEnd: Bool {
        minutes == Self.chapterEnd
    }

    mutating func set(minutes: Int, now: Date) {
        self.minutes = minutes == Self.chapterEnd ? minutes : max(minutes, 0)
        fired = false
        deadline = self.minutes > 0 ? now.addingTimeInterval(TimeInterval(self.minutes * 60)) : nil
    }

    /// Seconds left, nil when off or fired.
    func remaining(at now: Date) -> TimeInterval? {
        deadline.map { max(0, $0.timeIntervalSince(now)) }
    }

    func isDue(at now: Date) -> Bool {
        guard !fired, let deadline else { return false }
        return now >= deadline
    }

    /// Fires when due; true when it did.
    mutating func fire(at now: Date) -> Bool {
        guard isDue(at: now) else { return false }
        fired = true
        deadline = nil
        return true
    }

    /// Fires the "after this chapter" timer when a chapter's end is reached; true when it did.
    mutating func fireAtChapterEnd() -> Bool {
        guard untilChapterEnd, !fired else { return false }
        fired = true
        return true
    }

    /// Still reading: the same timer starts again; "after this chapter" turns off, as the next
    /// chapter is the reader's choice.
    mutating func resume(at now: Date) {
        set(minutes: untilChapterEnd ? 0 : minutes, now: now)
    }

    mutating func turnOff() {
        set(minutes: 0, now: Date())
    }

    static func title(minutes: Int) -> String {
        minutes == chapterEnd ? "After this chapter" : minutes > 0 ? "\(minutes) min" : "Off"
    }

    /// "12 min left", "Less than a minute left", or the choice's title when not running.
    func status(at now: Date) -> String {
        if untilChapterEnd, !fired {
            return "Stops after this chapter"
        }
        guard let remaining = remaining(at: now) else { return Self.title(minutes: minutes) }
        let left = Int((remaining / 60).rounded(.up))
        return remaining < 60 ? "Less than a minute left" : "\(left) min left"
    }
}

/// The sleep timer of one reader session.
@MainActor
@Observable
final class ReaderSleepTimer {
    private(set) var state = SleepTimerState()

    func set(minutes: Int) {
        state.set(minutes: minutes, now: Date())
    }

    func fireIfDue() -> Bool {
        state.fire(at: Date())
    }

    func fireAtChapterEnd() -> Bool {
        state.fireAtChapterEnd()
    }

    func resume() {
        state.resume(at: Date())
    }

    func turnOff() {
        state.turnOff()
    }

    #if DEBUG
        /// UI tests (`-uitest-sleep-timer`): a 15 minute timer that fires after a few seconds.
        func startForUITest() {
            state.set(minutes: 15, now: Date())
            state.moveDeadline(to: Date().addingTimeInterval(6))
        }
    #endif
}

#if DEBUG
    extension SleepTimerState {
        mutating func moveDeadline(to date: Date) {
            deadline = date
        }
    }
#endif

/// Runs the sleep timer over the reader: when it fires (on its clock, or at a chapter's end for
/// "after this chapter"), auto-scroll stops, the screen may sleep again, and the pages dim under
/// a small "Still reading?" that carries on (auto-scroll too) when tapped. The dimmed screen
/// takes every touch, so the next chapter doesn't open underneath.
struct ReaderSleepGuard: ViewModifier {
    let timer: ReaderSleepTimer
    let autoScroll: ReaderAutoScroll
    let webtoon: Bool
    let keepScreenOn: Bool
    /// The reader's count of chapter ends reached (`ReaderModel.chapterEndsReached`).
    var chapterEnds = 0

    @State private var wasScrolling = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if timer.state.fired {
                    StillReadingOverlay(minutes: timer.state.minutes, resume: resume) {
                        timer.turnOff()
                        UIApplication.shared.isIdleTimerDisabled = keepScreenOn
                    }
                    .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.6), value: timer.state.fired)
            .task(id: timer.state.deadline) {
                guard let deadline = timer.state.deadline else { return }
                try? await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow)))
                guard !Task.isCancelled, timer.fireIfDue() else { return }
                sleep()
            }
            .onChange(of: chapterEnds) {
                if timer.fireAtChapterEnd() {
                    sleep()
                }
            }
    }

    private func sleep() {
        wasScrolling = autoScroll.isRunning
        autoScroll.pause()
        UIApplication.shared.isIdleTimerDisabled = false
    }

    private func resume() {
        timer.resume()
        UIApplication.shared.isIdleTimerDisabled = keepScreenOn
        if wasScrolling {
            wasScrolling = false
            autoScroll.start(webtoon: webtoon)
        }
    }
}

/// The sleep timer's dimmed screen with its small question.
private struct StillReadingOverlay: View {
    let minutes: Int
    let resume: () -> Void
    let turnOff: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.75)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture(perform: resume)
                .accessibilityHidden(true)
            VStack(spacing: 10) {
                Image(systemName: "moon.zzz.fill").font(.title2).foregroundStyle(.white.opacity(0.8))
                Text("Still reading?").font(.headline)
                Text(minutes == SleepTimerState.chapterEnd ? "That's the end of the chapter. Tap to carry on."
                    : "Tap to carry on. The \(minutes) min timer starts again.")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.65))
                    .multilineTextAlignment(.center)
                HStack(spacing: 10) {
                    Button("Keep reading", action: resume)
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("sleep-resume")
                    Button("Turn off timer", action: turnOff)
                        .buttonStyle(.bordered)
                }
                .controlSize(.small)
                .padding(.top, 4)
            }
            .foregroundStyle(.white)
            .padding(20)
            .background { ReaderGlass(shape: RoundedRectangle(cornerRadius: 22, style: .continuous), tint: 0.5) }
            .environment(\.colorScheme, .dark)
            .padding(32)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sleep-overlay")
    }
}

/// The quick settings' sleep timer chip: off or 15 to 60 minutes, with the time left.
struct QuickSleepTimerChip: View {
    let timer: ReaderSleepTimer

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { context in
            let status = timer.state.status(at: context.date)
            Menu {
                Section("Sleep timer") {
                    ForEach(SleepTimerState.choices + [SleepTimerState.chapterEnd], id: \.self) { minutes in
                        Button {
                            timer.set(minutes: minutes)
                        } label: {
                            if minutes == timer.state.minutes {
                                Label(SleepTimerState.title(minutes: minutes), systemImage: "checkmark")
                            } else {
                                Text(SleepTimerState.title(minutes: minutes))
                            }
                        }
                    }
                }
            } label: {
                QuickChipLabel(
                    systemImage: timer.state.isOn ? "moon.zzz.fill" : "moon.zzz",
                    title: timer.state.isOn ? status : "Sleep timer",
                    highlighted: timer.state.isOn
                )
            }
            .accessibilityLabel("Sleep timer")
            .accessibilityValue(status)
            .accessibilityIdentifier("quick-sleep-timer")
        }
    }
}
