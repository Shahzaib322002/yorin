import MangaCore
import SwiftUI

/// Settings › Reading habits: the daily goal (a number or the Binge queue's plan), the streak and the reading lock.
/// With everything off it shows three tool cards and nothing about habits shows anywhere else.
struct ReadingHabitsSettingsView: View {
    @Environment(AppModel.self) private var app
    @Bindable private var settings = HabitSettings.shared
    private let plan = HabitPlan.shared
    private let lock = ReadingLock.shared
    @State private var showingInfo = false
    @State private var settingPIN = false
    @State private var changingPIN: PinChange?
    @State private var checkingPIN = false
    @State private var confirmingReset = false
    @State private var now = Date.now

    private struct Tool {
        let mono: String
        let tint: Color
        let title: String
        let detail: String
        let id: String
    }

    private enum PinChange: Identifiable {
        case verify, choose

        var id: Self {
            self
        }
    }

    var body: some View {
        List {
            if settings.goalEnabled {
                goalSection
                streakSection
                lockSection
            } else {
                offSection
            }
        }
        .navigationTitle("Reading habits")
        .navigationBarTitleDisplayMode(.large)
        .themedBackground()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showingInfo = true
                } label: {
                    Image(systemName: "info.circle")
                }
                .accessibilityLabel("How reading habits work")
                .accessibilityIdentifier("habits-info")
            }
        }
        .sheet(isPresented: $showingInfo) { ReadingHabitsInfoSheet() }
        .sheet(isPresented: $settingPIN) {
            PinSetupSheet(title: "Set a PIN") { pin in
                if lock.setPIN(pin) {
                    settings.readingLock = true
                }
            }
        }
        .sheet(isPresented: $checkingPIN) {
            PinCheckSheet(title: "Turn off the lock") { lock.turnOff() }
        }
        .sheet(item: $changingPIN) { step in
            switch step {
            case .verify:
                // The same sheet moves on to choosing the new PIN.
                PinCheckSheet(title: "Change PIN", dismissesWhenDone: false) { changingPIN = .choose }
            case .choose:
                PinSetupSheet(title: "New PIN") { lock.setPIN($0) }
            }
        }
        .confirmationDialog("Forgot your PIN?", isPresented: $confirmingReset, titleVisibility: .visible) {
            Button("Start 24-hour reset") { lock.requestReset() }
        } message: {
            Text("The reading lock turns off after 24 hours, and the PIN is cleared.")
        }
        .task {
            #if DEBUG
                if ProcessInfo.processInfo.arguments.contains(HabitsDebugSeed.infoArgument) {
                    showingInfo = true
                }
            #endif
            await HabitStore.shared.refresh(database: app.database)
            await plan.refresh(app: app)
        }
        .task {
            while !Task.isCancelled {
                now = .now
                lock.applyResetIfReady(now: now)
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    // MARK: Off

    @ViewBuilder
    private var offSection: some View {
        Section {
            Text("Optional tools for reading a little every day. Everything here is off until you turn it on.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 4, trailing: 4))
        }
        Section {
            toolCard(Tool(
                mono: "7", tint: .orange, title: "Daily goal",
                detail: "A number of chapters a day, or a plan from your Binge queue. "
                    + "Shows a small “7/10 today” pill on Library.",
                id: "habits-card-goal"
            ), isOn: Binding(get: { false }, set: { settings.goalEnabled = $0 }))
            toolCard(Tool(
                mono: "12", tint: .red, title: "Streak",
                detail: "Counts the days in a row you met your goal. Comes with the goal.",
                id: "habits-card-streak"
            ), isOn: Binding(get: { false }, set: { settings.goalEnabled = $0 }))
            toolCard(Tool(
                mono: "PIN", tint: .blue, title: "Reading lock",
                detail: "Stops reading once today’s goal is met. Your PIN lets you keep going.",
                id: "habits-card-lock"
            ), isOn: .constant(false))
                .disabled(true)
                .opacity(0.6)
        } footer: {
            Text("Turn on Daily goal first; the lock needs a goal. With everything off, nothing about habits "
                + "shows anywhere in the app.")
        }
    }

    private func toolCard(_ tool: Tool, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            HStack(alignment: .top, spacing: 12) {
                Text(tool.mono)
                    .font(.subheadline.weight(.heavy))
                    .foregroundStyle(tool.tint)
                    .frame(width: 38, height: 38)
                    .background(tool.tint.opacity(0.16), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(tool.title).font(.headline)
                    Text(tool.detail).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityIdentifier(tool.id)
        .themedRows()
    }

    // MARK: Daily goal

    private var goalSection: some View {
        Section {
            Toggle("Daily goal", isOn: $settings.goalEnabled)
                .accessibilityIdentifier("habits-goal-toggle")
            VStack(alignment: .leading, spacing: 8) {
                Picker("Count the goal", selection: $settings.goalMode) {
                    Text("A number").tag(HabitSettings.GoalMode.number)
                    Text("From my queue").tag(HabitSettings.GoalMode.queue)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityIdentifier("habits-goal-mode")
                Text(settings.goalMode == .queue
                    ? "Your goal is the chapters a day you set on each series in the Binge queue. "
                    + "Only those chapters count."
                    : "Every chapter you finish counts.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if settings.goalMode == .queue {
                NavigationLink {
                    BingeQueueView(todayList: true)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Today's plan")
                        Text(planSummary).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("habits-plan-row")
            } else {
                Stepper(value: $settings.dailyGoal, in: HabitSettings.goalRange) {
                    Text(settings.dailyGoal == 1 ? "1 chapter a day" : "\(settings.dailyGoal) chapters a day")
                        .monospacedDigit()
                }
            }
            Toggle(isOn: $settings.readerToast) {
                Text("Show progress in the reader")
                Text("“Chapter 7 today · 4 left”")
            }
        } header: {
            Text("Daily goal")
        }
        .themedRows()
    }

    private var planSummary: String {
        let chapters = plan.target == 1 ? "1 chapter" : "\(plan.target) chapters"
        let series = plan.rows.count == 1 ? "1 series" : "\(plan.rows.count) series"
        return plan.rows.isEmpty ? "Set chapters a day in the Binge queue" : "\(chapters) from \(series)"
    }

    // MARK: Streak

    private var streakSection: some View {
        Section {
            HStack(spacing: 10) {
                streakCard("Current", plan.streakText, accent: true)
                streakCard("Best", plan.bestText, accent: false)
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        } header: {
            Text("Streak")
        }
    }

    private func streakCard(_ title: String, _ value: String, accent: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value)
                .font(.title2.weight(.heavy))
                .foregroundStyle(accent ? Color.orange : Color.primary)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .themedCard(padding: 14)
        .accessibilityElement(children: .combine)
    }

    // MARK: Reading lock

    private var lockBinding: Binding<Bool> {
        Binding(
            get: { settings.readingLock },
            set: { on in
                if on {
                    if lock.hasPIN {
                        settings.readingLock = true
                    } else {
                        settingPIN = true
                    }
                } else if lock.hasPIN {
                    checkingPIN = true
                } else {
                    lock.turnOff()
                }
            }
        )
    }

    private var lockSection: some View {
        Section {
            Toggle(isOn: lockBinding) {
                Text("Stop reading when today's goal is met")
                Text("Unlock with your PIN")
            }
            .accessibilityIdentifier("habits-lock-toggle")
            if settings.readingLock, lock.hasPIN {
                Button {
                    changingPIN = .verify
                } label: {
                    HStack {
                        Text("Change PIN")
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                }
                .foregroundStyle(Color.primary)
                .accessibilityIdentifier("habits-change-pin")
                forgotRow
            }
        } header: {
            Text("Reading lock")
        } footer: {
            Text("The lock starts at the next chapter you open, never mid-chapter, and lifts at midnight. "
                + "Video isn't locked. The PIN stays on this iPhone. Forgot PIN turns the lock off after 24 hours.")
        }
        .themedRows()
    }

    @ViewBuilder
    private var forgotRow: some View {
        if let reset = lock.reset(now: now) {
            VStack(alignment: .leading, spacing: 4) {
                Text("The lock turns off in \(ReadingLock.countdown(reset.remainingMs))")
                Button("Cancel reset") { lock.cancelReset() }
                    .font(.subheadline)
            }
            .accessibilityIdentifier("habits-reset-countdown")
        } else {
            Button("Forgot PIN") { confirmingReset = true }
                .accessibilityIdentifier("habits-forgot-pin")
        }
    }
}

/// The ⓘ sheet: "How reading habits work".
struct ReadingHabitsInfoSheet: View {
    @Environment(\.dismiss) private var dismiss

    private struct Step: Identifiable {
        let number: String
        let tint: Color
        let title: String
        let body: String
        let example: String

        var id: String {
            number
        }
    }

    private let steps = [
        Step(
            number: "1", tint: .orange, title: "Set a daily goal",
            body: "Pick a number, or give each series in your Binge queue its own chapters a day.",
            example: "One Piece 4 · Punpun 4 · Usogui 3"
        ),
        Step(
            number: "2", tint: .red, title: "Keep a streak",
            body: "Every day you meet the goal adds one. Miss a day and it starts again.",
            example: "12 days · best 30"
        ),
        Step(
            number: "3", tint: .blue, title: "Lock when you’re done",
            body: "Optional. After today’s goal, the next chapter you open asks for your PIN. It unlocks at midnight.",
            example: "Forgot the PIN? It resets after 24 hours."
        ),
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Three small tools. Use one, all, or none.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    ForEach(steps) { step in
                        HStack(alignment: .top, spacing: 12) {
                            Text(step.number)
                                .font(.subheadline.weight(.heavy))
                                .foregroundStyle(step.tint)
                                .frame(width: 32, height: 32)
                                .background(step.tint.opacity(0.16), in: Circle())
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(step.title).font(.headline)
                                Text(step.body).font(.subheadline).foregroundStyle(.secondary)
                                Text(step.example)
                                    .font(.caption.weight(.medium))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(Color.primary.opacity(0.08), in: Capsule())
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                    Text("Your goal, plan and streak sync with your other devices. The PIN stays on this iPhone, and "
                        + "video is never locked.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button("Got it") { dismiss() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .frame(maxWidth: .infinity)
                        .accessibilityIdentifier("habits-info-done")
                }
                .padding(20)
            }
            .navigationTitle("How reading habits work")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.large])
        .accessibilityIdentifier("habits-info-sheet")
    }
}

/// The Settings list's "Reading habits" row, showing "Off" while nothing of it is in use.
struct HabitsSettingsRowLabel: View {
    let section: SettingsView.Section

    var body: some View {
        HStack {
            SettingsLabel(section.title, systemImage: section.systemImage, color: section.color)
            Spacer()
            Text(value).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("settings.habits.row")
    }

    private var value: String {
        let habits = HabitSettings.shared
        guard habits.goalEnabled else { return "Off" }
        return habits.goalMode == .queue ? "Queue" : "\(habits.dailyGoal) a day"
    }
}
