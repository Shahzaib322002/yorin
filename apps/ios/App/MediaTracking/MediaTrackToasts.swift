import Observation
import SwiftUI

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
