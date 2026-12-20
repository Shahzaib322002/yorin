import MangaData
import NovelCore
import SwiftUI

/// The reader's scrubber: a track with a tick between chapters (a whole book) or none (one chapter), a thumb, and a
/// label naming the chapter while it is dragged. VoiceOver adjusts it by chapter or by tenths.
struct NovelScrubber: View {
    let value: Double
    var ticks: [Double] = []
    let tint: Color
    let track: Color
    var thumb: Color = .novelsAccent
    let label: (Double) -> String
    let accessibilityName: String
    var onCommit: (Double) -> Void
    var onAdjust: (Int) -> Void
    var onInteract: () -> Void = {}

    @State private var dragging: Double?

    var body: some View {
        GeometryReader { proxy in
            let width = max(1, proxy.size.width)
            let shown = dragging ?? value
            ZStack(alignment: .leading) {
                Capsule().fill(track).frame(height: 4)
                Capsule().fill(Color.novelsAccent).frame(width: width * shown, height: 4)
                ForEach(ticks, id: \.self) { tick in
                    Rectangle()
                        .fill(tick < shown ? Color.novelsOnAccent.opacity(0.55) : tint.opacity(0.4))
                        .frame(width: 1.5, height: 10)
                        .offset(x: width * tick - 0.75)
                }
                Circle()
                    .fill(thumb)
                    .frame(width: dragging == nil ? 18 : 24, height: dragging == nil ? 18 : 24)
                    .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                    .offset(x: width * shown - (dragging == nil ? 9 : 12))
            }
            .frame(height: 44)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        dragging = min(1, max(0, drag.location.x / width))
                        onInteract()
                    }
                    .onEnded { drag in
                        let end = min(1, max(0, drag.location.x / width))
                        dragging = nil
                        onCommit(end)
                    }
            )
            .overlay(alignment: .topLeading) {
                if let dragging {
                    Text(label(dragging))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.novelsOnAccent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.novelsAccent, in: Capsule())
                        .fixedSize()
                        .position(x: min(max(width * dragging, 70), width - 70), y: -16)
                        .allowsHitTesting(false)
                }
            }
        }
        .frame(height: 44)
        .accessibilityElement()
        .accessibilityLabel(accessibilityName)
        .accessibilityValue(label(value))
        .accessibilityAdjustableAction { direction in
            onAdjust(direction == .increment ? 1 : -1)
        }
    }
}

/// A short line over the page: "Bookmark added".
struct NovelReaderToast: View {
    let text: String
    let palette: NovelReaderPalette

    var body: some View {
        Text(text)
            .font(.footnote.weight(.semibold))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(palette.text.opacity(0.92), in: Capsule())
            .foregroundStyle(palette.background)
            .accessibilityAddTraits(.updatesFrequently)
    }
}

/// The bar that stays while a search is on: the match count, previous and next, the result list and close.
struct NovelFindBar: View {
    let model: NovelReaderModel
    let palette: NovelReaderPalette

    var body: some View {
        let extras = model.extras
        HStack(spacing: 4) {
            Button {
                extras.searchOpen = true
            } label: {
                Image(systemName: "list.bullet").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Search results")
            Text(extras.matchCount > 0 ? "\(extras.matchAt + 1) of \(extras.matchCount)" : "No matches here")
                .font(.footnote.weight(.semibold).monospacedDigit())
                .frame(maxWidth: .infinity)
            Button { model.stepSearch(-1) } label: {
                Image(systemName: "chevron.up").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Previous match")
            Button { model.stepSearch(1) } label: {
                Image(systemName: "chevron.down").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Next match")
            Button { model.closeSearch() } label: {
                Image(systemName: "xmark").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Close search")
        }
        .font(.body.weight(.semibold))
        .foregroundStyle(palette.text)
        .padding(.horizontal, 8)
        .background(palette.background.opacity(0.96))
        .overlay(alignment: .top) { Divider().overlay(palette.text.opacity(0.15)) }
    }
}

/// The card at the end of a book: "You finished <title>".
struct NovelEndOfBookCard: View {
    let model: NovelReaderModel
    let palette: NovelReaderPalette
    let onRate: () -> Void
    let onBack: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.seal")
                .font(.system(size: 34))
                .foregroundStyle(Color.novelsAccent)
                .accessibilityHidden(true)
            Text("You finished \(model.novel?.title ?? "the book")")
                .font(.system(.title3, design: .serif, weight: .semibold))
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 8) {
                Button(action: onRate) {
                    Label("Rate", systemImage: "star").frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.novelsAccent)
                .foregroundStyle(Color.novelsOnAccent)
                Button { model.markBookFinished() } label: {
                    Label("Mark finished", systemImage: "checkmark.circle").frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                Button { model.readAgain() } label: {
                    Label("Read again", systemImage: "arrow.counterclockwise")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                Button(action: onBack) {
                    Text("Back to the book").frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.plain)
                .font(.subheadline.weight(.semibold))
            }
        }
        .tint(palette.text)
        .foregroundStyle(palette.text)
        .padding(22)
        .frame(maxWidth: 360)
        .background(palette.background, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(palette.text.opacity(0.12)))
        .shadow(color: .black.opacity(0.25), radius: 24, y: 8)
        .padding(24)
        .accessibilityElement(children: .contain)
    }
}
