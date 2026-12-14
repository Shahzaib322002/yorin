import SwiftUI

/// The tracking toasts over the player ("AniList updated · Episode 5"). Passive: the remote has no way to press
/// Undo while a video plays, so they show a line and go. A toast that would stay (a failure) leaves after 8 seconds.
struct TVTrackToasts: View {
    let center: MediaTrackToastCenter

    var body: some View {
        VStack(spacing: 12) {
            ForEach(center.toasts) { toast in
                HStack(spacing: 16) {
                    Image(systemName: toast.style == .failure ? "exclamationmark.triangle.fill"
                        : "checkmark.circle.fill")
                        .foregroundStyle(toast.style == .failure ? Color.orange : TVTheme.text)
                    Text(toast.message)
                        .font(TVTheme.Fonts.captionMedium)
                        .foregroundStyle(TVTheme.text)
                        .lineLimit(2)
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 16)
                .background(Color.black.opacity(0.72), in: Capsule())
                .transition(.move(edge: .top).combined(with: .opacity))
                .task(id: toast.id) {
                    guard toast.persistent else { return }
                    try? await Task.sleep(for: .seconds(8))
                    center.dismiss(toast.id)
                }
            }
        }
        .padding(.top, 60)
        .animation(.easeOut(duration: 0.25), value: center.toasts)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .allowsHitTesting(false)
        .accessibilityElement(children: .contain)
    }
}
