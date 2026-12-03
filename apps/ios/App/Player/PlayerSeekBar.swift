import MediaCore
import SwiftUI

/// The seek bar: buffered and played layers, a notch range for each skip segment, and a thumb that grows while
/// dragged with the target time above it. Only this view (and the subtitles) follows the 4 Hz clock.
struct PlayerSeekBar: View {
    let model: PlayerModel

    @Environment(\.palette) private var palette
    @State private var dragMs: Int64?

    private static let height: CGFloat = 4
    private static let thumb: CGFloat = 14

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let clock = model.clock
            let duration = max(clock.durationMs, 1)
            let shown = dragMs ?? clock.positionMs
            ZStack(alignment: .leading) {
                Canvas { context, size in
                    draw(in: &context, size: size, played: shown, buffered: clock.bufferedMs, duration: duration)
                }
                Circle()
                    .fill(.white)
                    .frame(width: Self.thumb, height: Self.thumb)
                    .scaleEffect(dragMs == nil ? 1 : 1.35)
                    .shadow(color: .black.opacity(0.35), radius: 3)
                    .offset(x: Self.x(for: shown, duration: duration, width: width) - Self.thumb / 2)
                if let dragMs {
                    Text(PlayerGestureMath.time(dragMs))
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background { ReaderGlass(shape: Capsule(), tint: 0.5) }
                        .fixedSize()
                        .position(x: Self.x(for: dragMs, duration: duration, width: width), y: -18)
                }
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(drag(width: width, duration: duration))
        }
        .frame(height: 28)
        .animation(.easeOut(duration: 0.12), value: dragMs == nil)
        .accessibilityElement()
        .accessibilityLabel("Playback position")
        .accessibilityValue(PlayerGestureMath.time(model.positionMs))
        .accessibilityAdjustableAction { direction in
            model.seek(byMs: direction == .increment ? 10000 : -10000)
        }
        .accessibilityIdentifier("player.seekbar")
    }

    nonisolated static func x(for ms: Int64, duration: Int64, width: CGFloat) -> CGFloat {
        guard duration > 0 else { return 0 }
        return width * CGFloat(min(max(Double(ms) / Double(duration), 0), 1))
    }

    nonisolated static func ms(at x: CGFloat, width: CGFloat, duration: Int64) -> Int64 {
        guard width > 0 else { return 0 }
        return Int64(Double(min(max(x / width, 0), 1)) * Double(duration))
    }

    private func draw(
        in context: inout GraphicsContext,
        size: CGSize,
        played: Int64,
        buffered: Int64,
        duration: Int64
    ) {
        let midY = size.height / 2
        let track = CGRect(x: 0, y: midY - Self.height / 2, width: size.width, height: Self.height)
        context.fill(Path(roundedRect: track, cornerRadius: 2), with: .color(.white.opacity(0.22)))
        var bufferedRect = track
        bufferedRect.size.width = Self.x(for: buffered, duration: duration, width: size.width)
        context.fill(Path(roundedRect: bufferedRect, cornerRadius: 2), with: .color(.white.opacity(0.4)))
        for segment in model.skips {
            let start = Self.x(for: segment.startMs, duration: duration, width: size.width)
            let end = Self.x(for: segment.endMs, duration: duration, width: size.width)
            let notch = CGRect(x: start, y: track.minY - 1, width: max(end - start, 2), height: Self.height + 2)
            context.fill(Path(roundedRect: notch, cornerRadius: 1), with: .color(.yellow.opacity(0.55)))
        }
        var playedRect = track
        playedRect.size.width = Self.x(for: played, duration: duration, width: size.width)
        context.fill(Path(roundedRect: playedRect, cornerRadius: 2), with: .color(palette.primary))
    }

    private func drag(width: CGFloat, duration: Int64) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if dragMs == nil {
                    model.scrubbing = true
                    Haptics.play(.selection)
                }
                dragMs = Self.ms(at: value.location.x, width: width, duration: duration)
            }
            .onEnded { value in
                model.seek(toMs: Self.ms(at: value.location.x, width: width, duration: duration))
                dragMs = nil
                model.scrubbing = false
                model.scheduleHide()
            }
    }
}
