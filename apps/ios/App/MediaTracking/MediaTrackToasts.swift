import Observation
import SwiftUI

/// One tracking toast: "AniList updated · Episode 5 · Undo", a failure that stays until dismissed, the Ask mode's
/// "Update AniList to episode 5?", or the first-play "Track on AniList?".
struct MediaTrackToast: Identifiable, Equatable {
    enum Style: Equatable {
        case success
        case failure
        case question
    }

    let id = UUID()
    var message: String
    var style: Style
    /// The button ("Undo", "Update", "Track", "Retry", "Log in again"), nil for none.
    var actionTitle: String?
    /// Stays until dismissed (failures, questions).
    var persistent: Bool
}

/// The toasts the player and the app show, newest last; at most three at a time.
@MainActor
@Observable
final class MediaTrackToastCenter {
    private(set) var toasts: [MediaTrackToast] = []
    @ObservationIgnored private var actions: [UUID: @MainActor () async -> Void] = [:]
    @ObservationIgnored private var dismissals: [UUID: @MainActor () -> Void] = [:]
    @ObservationIgnored var successDuration: Duration = .seconds(6)

    @discardableResult
    func show(
        _ message: String,
        style: MediaTrackToast.Style,
        actionTitle: String? = nil,
        action: (@MainActor () async -> Void)? = nil,
        onDismiss: (@MainActor () -> Void)? = nil
    ) -> UUID {
        let toast = MediaTrackToast(
            message: message,
            style: style,
            actionTitle: actionTitle,
            persistent: style != .success
        )
        toasts.append(toast)
        if toasts.count > 3 {
            let dropped = toasts.removeFirst()
            forget(dropped.id)
        }
        actions[toast.id] = action
        dismissals[toast.id] = onDismiss
        AccessibilityNotification.Announcement(message).post()
        if !toast.persistent {
            let id = toast.id
            let duration = successDuration
            Task { [weak self] in
                try? await Task.sleep(for: duration)
                self?.expire(id)
            }
        }
        return toast.id
    }

    /// The toast's button.
    func perform(_ id: UUID) async {
        let action = actions[id]
        remove(id)
        await action?()
    }

    /// The close button.
    func dismiss(_ id: UUID) {
        let onDismiss = dismissals[id]
        remove(id)
        onDismiss?()
    }

    private func expire(_ id: UUID) {
        remove(id)
    }

    private func remove(_ id: UUID) {
        toasts.removeAll { $0.id == id }
        forget(id)
    }

    private func forget(_ id: UUID) {
        actions[id] = nil
        dismissals[id] = nil
    }
}

/// Shows `MediaTrackToastCenter`'s toasts at the top: over the player, and over the app's tabs.
struct MediaTrackToastOverlay: View {
    let center: MediaTrackToastCenter
    var topPadding: CGFloat = 8

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 8) {
            ForEach(center.toasts) { toast in
                row(toast)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .padding(.top, topPadding)
        .padding(.horizontal, 12)
        .frame(maxWidth: 520)
        .animation(reduceMotion ? nil : .snappy, value: center.toasts)
    }

    private func row(_ toast: MediaTrackToast) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon(toast.style))
                .foregroundStyle(tint(toast.style))
                .accessibilityHidden(true)
            Text(toast.message)
                .font(.subheadline.weight(.medium))
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let title = toast.actionTitle {
                Button(title) {
                    Task { await center.perform(toast.id) }
                }
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.borderless)
            }
            if toast.persistent {
                Button {
                    center.dismiss(toast.id)
                } label: {
                    Image(systemName: "xmark").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Dismiss")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassBackground(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.15), radius: 8, y: 3)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("media-track-toast")
    }

    private func icon(_ style: MediaTrackToast.Style) -> String {
        switch style {
        case .success: "checkmark.circle.fill"
        case .failure: "exclamationmark.triangle.fill"
        case .question: "link.badge.plus"
        }
    }

    private func tint(_ style: MediaTrackToast.Style) -> Color {
        switch style {
        case .success: .green
        case .failure: .orange
        case .question: .accentColor
        }
    }
}
