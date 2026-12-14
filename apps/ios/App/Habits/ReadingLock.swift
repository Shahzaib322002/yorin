import Foundation
import MangaCore
import Observation
import SwiftUI

/// The reading lock (`docs/reading-plan.md`, Behaviour 6 and 7): after today's goal is met, the next manga or novel
/// chapter opened asks for a PIN. The PIN is kept in the Keychain on this device only; the unlock and the forgot-PIN
/// request are device-only settings.
@MainActor
@Observable
final class ReadingLock {
    static let shared = ReadingLock()
    nonisolated static let pinKey = "habits_lock_pin"

    @ObservationIgnored private let settings: HabitSettings
    @ObservationIgnored private let plan: HabitPlan
    /// Bumped when the PIN or a reset changes, so views reading `hasPIN` follow.
    private(set) var revision = 0

    init(settings: HabitSettings = .shared, plan: HabitPlan = .shared) {
        self.settings = settings
        self.plan = plan
    }

    var hasPIN: Bool {
        _ = revision
        return Keychain.get(Self.pinKey) != nil
    }

    static func nowMillis(_ date: Date = .now) -> Int64 {
        Int64(date.timeIntervalSince1970 * 1000)
    }

    /// Whether opening a chapter now shows the lock sheet.
    func state(now: Date = .now, inChapter: Bool = false) -> ReadingPlan.LockState {
        ReadingPlan.lockState(
            now: Self.nowMillis(now),
            lockOn: settings.lockActive,
            goalMet: plan.goalMet && plan.isFresh(now: now),
            unlockedUntil: settings.unlockedUntil,
            inChapter: inChapter
        )
    }

    // MARK: PIN

    func verify(_ pin: String) -> Bool {
        Keychain.get(Self.pinKey) == pin
    }

    /// Stores a new PIN; false when it isn't 4 to 6 digits.
    @discardableResult
    func setPIN(_ pin: String) -> Bool {
        guard ReadingPlan.pinValid(pin) else { return false }
        Keychain.set(pin, for: Self.pinKey)
        revision += 1
        return true
    }

    /// A correct PIN lets reading go on until the next local midnight.
    func unlock(with pin: String, now: Date = .now) -> Bool {
        guard verify(pin) else { return false }
        settings.unlockedUntil = ReadingPlan.unlockUntil(now: now, calendar: .current)
        return true
    }

    /// Turns the lock off (the PIN is known) and clears what belonged to it.
    func turnOff() {
        settings.readingLock = false
        clearDeviceState()
    }

    private func clearDeviceState() {
        Keychain.set(nil, for: Self.pinKey)
        settings.unlockedUntil = nil
        settings.resetRequestedAt = nil
        revision += 1
    }

    // MARK: Forgot PIN

    func requestReset(now: Date = .now) {
        guard settings.resetRequestedAt == nil else { return }
        settings.resetRequestedAt = Self.nowMillis(now)
        revision += 1
    }

    func cancelReset() {
        settings.resetRequestedAt = nil
        revision += 1
    }

    /// The wait for the reset in progress; nil when none was asked.
    func reset(now: Date = .now) -> ReadingPlan.PinReset? {
        _ = revision
        return settings.resetRequestedAt.map { ReadingPlan.pinReset(requestedAt: $0, now: Self.nowMillis(now)) }
    }

    /// Once the 24 hours are over the lock turns off and the PIN, unlock and request are cleared.
    @discardableResult
    func applyResetIfReady(now: Date = .now) -> Bool {
        guard let reset = reset(now: now), reset.ready else { return false }
        turnOff()
        return true
    }

    /// "23 h 59 min" for the countdown.
    static func countdown(_ remainingMs: Int64) -> String {
        let minutes = Int((remainingMs + 59999) / 60000)
        return minutes >= 60 ? "\(minutes / 60) h \(minutes % 60) min" : "\(max(minutes, 1)) min"
    }
}

// MARK: - Keypad

/// A numeric keypad with a row of dots for the PIN typed so far. Big hit targets that grow with Dynamic Type, and
/// spoken labels for each key.
struct PinKeypad: View {
    @Binding var entry: String
    var maxLength = 6
    /// Called when a digit is added.
    var onChange: (() -> Void)?

    @ScaledMetric(relativeTo: .title) private var keySize = 64

    private static let rows = [["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"], ["", "0", "⌫"]]

    var body: some View {
        VStack(spacing: 18) {
            dots
            VStack(spacing: 12) {
                ForEach(Self.rows, id: \.self) { row in
                    HStack(spacing: 18) {
                        ForEach(row, id: \.self) { key in
                            keyView(key)
                        }
                    }
                }
            }
        }
    }

    private var dots: some View {
        HStack(spacing: 14) {
            ForEach(0 ..< max(entry.count, 4), id: \.self) { index in
                Circle()
                    .fill(index < entry.count ? Color.primary : Color.primary.opacity(0.18))
                    .frame(width: 13, height: 13)
            }
        }
        .frame(minHeight: 20)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.isEmpty ? "No digits entered" : "\(entry.count) digits entered")
        .accessibilityIdentifier("pin-dots")
    }

    @ViewBuilder
    private func keyView(_ key: String) -> some View {
        if key.isEmpty {
            Color.clear.frame(width: keySize, height: keySize).accessibilityHidden(true)
        } else {
            Button {
                press(key)
            } label: {
                Group {
                    if key == "⌫" {
                        Image(systemName: "delete.left").font(.title2)
                    } else {
                        Text(key).font(.title.weight(.medium)).monospacedDigit()
                    }
                }
                .frame(width: keySize, height: keySize)
                .background(Color.primary.opacity(key == "⌫" ? 0 : 0.08), in: Circle())
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.primary)
            .accessibilityLabel(key == "⌫" ? "Delete" : key)
            .accessibilityIdentifier("pin-key-\(key == "⌫" ? "delete" : key)")
        }
    }

    private func press(_ key: String) {
        if key == "⌫" {
            guard !entry.isEmpty else { return }
            entry.removeLast()
        } else if entry.count < maxLength {
            entry.append(key)
        }
        onChange?()
    }
}

// MARK: - Choosing and asking for the PIN

/// Setting a PIN: 4 to 6 digits, entered twice.
struct PinSetupSheet: View {
    let title: String
    let onDone: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var first: String?
    @State private var entry = ""
    @State private var message: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 22) {
                Text(first == nil ? "Choose a PIN of 4 to 6 digits" : "Enter it again to confirm")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                Text(message ?? " ")
                    .font(.subheadline)
                    .foregroundStyle(.red)
                    .frame(minHeight: 20)
                PinKeypad(entry: $entry) { message = nil }
                Button(first == nil ? "Next" : "Set PIN") { submit() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(!ReadingPlan.pinValid(entry))
                    .accessibilityIdentifier("pin-submit")
                Spacer(minLength: 0)
            }
            .padding(24)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .presentationDetents([.large])
    }

    private func submit() {
        guard ReadingPlan.pinValid(entry) else { return }
        guard let firstEntry = first else {
            first = entry
            entry = ""
            return
        }
        if firstEntry == entry {
            onDone(entry)
            dismiss()
        } else {
            message = "The PINs don't match. Start again."
            first = nil
            entry = ""
        }
    }
}

/// Asking for the PIN to turn the lock off or change it.
struct PinCheckSheet: View {
    let title: String
    var dismissesWhenDone = true
    let onDone: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var entry = ""
    @State private var wrong = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 22) {
                Text("Enter your PIN").font(.headline)
                Text(wrong ? "That's not your PIN." : " ")
                    .font(.subheadline)
                    .foregroundStyle(.red)
                PinKeypad(entry: $entry) { wrong = false }
                Button("Continue") { check() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(!ReadingPlan.pinValid(entry))
                    .accessibilityIdentifier("pin-submit")
                Spacer(minLength: 0)
            }
            .padding(24)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .presentationDetents([.large])
    }

    private func check() {
        if ReadingLock.shared.verify(entry) {
            onDone()
            if dismissesWhenDone {
                dismiss()
            }
        } else {
            wrong = true
            entry = ""
            Haptics.play(.failure)
        }
    }
}

// MARK: - The lock sheet

/// What the lock sheet shows (the numbers come from the plan, or from a seed).
struct LockSummary: Equatable {
    var done: Int
    var target: Int
    var streak: Int
}

/// "Today's reading is done": covers a manga or novel chapter that was just opened until the PIN is entered or the
/// reader is closed. Set `LockCover` over the reader with `.readingLock(...)`.
struct ReadingLockSheet: View {
    let summary: LockSummary
    let onUnlock: () -> Void
    let onClose: () -> Void

    @State private var lock = ReadingLock.shared
    @State private var entry = ""
    @State private var wrong = false
    @State private var settingPIN = false
    @State private var confirmingReset = false
    @State private var now = Date.now

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: "moon.stars.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(YorinColors.moon)
                    .accessibilityHidden(true)
                Text("Today's reading is done")
                    .font(.title.weight(.bold))
                    .multilineTextAlignment(.center)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                if summary.streak > 0 {
                    Label(
                        summary.streak == 1 ? "1-day streak" : "\(summary.streak)-day streak",
                        systemImage: "flame.fill"
                    )
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.orange.opacity(0.15), in: Capsule())
                }
                if !lock.hasPIN {
                    noPIN
                } else if let reset = lock.reset(now: now), !reset.ready {
                    waiting(reset)
                } else {
                    unlockArea
                }
                HStack {
                    Button("Close", action: onClose)
                        .accessibilityIdentifier("lock-close")
                    Spacer()
                    if lock.hasPIN, lock.reset(now: now) == nil {
                        Button("Forgot PIN") { confirmingReset = true }
                            .accessibilityIdentifier("lock-forgot")
                    }
                }
                .padding(.top, 8)
            }
            .padding(24)
            .frame(maxWidth: 420)
            .frame(maxWidth: .infinity)
        }
        .background(Color(.systemBackground).ignoresSafeArea())
        .accessibilityIdentifier("reading-lock")
        .sheet(isPresented: $settingPIN) {
            PinSetupSheet(title: "Set a PIN") { pin in
                lock.setPIN(pin)
            }
        }
        .confirmationDialog(
            "Forgot your PIN?",
            isPresented: $confirmingReset,
            titleVisibility: .visible
        ) {
            Button("Start 24-hour reset") { lock.requestReset() }
        } message: {
            Text("The reading lock turns off after 24 hours. Until then it stays on.")
        }
        .task {
            // The countdown moves; a finished reset turns the lock off.
            while !Task.isCancelled {
                now = .now
                if lock.applyResetIfReady(now: now) {
                    onUnlock()
                    return
                }
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    private var subtitle: String {
        let chapters = summary.target == 1 ? "1 chapter" : "\(summary.done) of \(summary.target) chapters"
        return "\(chapters) · back tomorrow"
    }

    private var unlockArea: some View {
        VStack(spacing: 18) {
            Text("Enter your PIN to keep reading today")
                .font(.subheadline.weight(.medium))
                .multilineTextAlignment(.center)
            Text(wrong ? "That's not your PIN." : " ")
                .font(.footnote)
                .foregroundStyle(.red)
            PinKeypad(entry: $entry) {
                wrong = false
                if lock.verify(entry) {
                    unlock()
                }
            }
            Button("Unlock with PIN") { unlock() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!ReadingPlan.pinValid(entry))
                .accessibilityIdentifier("lock-unlock")
        }
    }

    private var noPIN: some View {
        VStack(spacing: 12) {
            Text("The lock is on, but this device has no PIN yet. Set one to unlock reading.")
                .font(.subheadline)
                .multilineTextAlignment(.center)
            Button("Set a PIN") { settingPIN = true }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .accessibilityIdentifier("lock-set-pin")
        }
    }

    private func waiting(_ reset: ReadingPlan.PinReset) -> some View {
        VStack(spacing: 10) {
            Text("The lock turns off in \(ReadingLock.countdown(reset.remainingMs))")
                .font(.headline)
                .multilineTextAlignment(.center)
            Text("You asked to reset a forgotten PIN. You can still unlock with the PIN until then.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Enter PIN instead") { lock.cancelReset() }
                .accessibilityIdentifier("lock-cancel-reset")
        }
    }

    private func unlock() {
        if lock.unlock(with: entry) {
            Haptics.play(.success)
            onUnlock()
        } else if ReadingPlan.pinValid(entry) {
            wrong = true
            entry = ""
            Haptics.play(.failure)
        }
    }
}

/// Covers a chapter with the lock sheet when opening it finds the lock closed; checked when the screen appears and
/// whenever the chapter changes, never while one is being read.
struct ReadingLockModifier: ViewModifier {
    /// Changes when another chapter opens.
    let chapter: Int64?

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var locked = false
    @State private var lastChecked: Int64?

    func body(content: Content) -> some View {
        content
            .overlay {
                if locked {
                    ReadingLockSheet(
                        summary: LockSummary(
                            done: HabitPlan.shared.done,
                            target: HabitPlan.shared.target,
                            streak: HabitPlan.shared.streak.current
                        ),
                        onUnlock: { locked = false },
                        onClose: { dismiss() }
                    )
                    .transition(.opacity)
                }
            }
            .task(id: chapter) {
                guard chapter != nil, chapter != lastChecked else { return }
                lastChecked = chapter
                let settings = HabitSettings.shared
                guard settings.lockActive else { return }
                // What is known answers at once; then today's reading is read again to be sure.
                if HabitPlan.shared.isFresh() {
                    locked = ReadingLock.shared.state(inChapter: false) == .locked
                }
                await HabitStore.shared.refresh(database: app.database)
                await HabitPlan.shared.refresh(app: app)
                locked = ReadingLock.shared.state(inChapter: false) == .locked
            }
    }
}

extension View {
    /// The reading lock over a manga or novel reader.
    func readingLock(chapter: Int64?) -> some View {
        modifier(ReadingLockModifier(chapter: chapter))
    }
}
