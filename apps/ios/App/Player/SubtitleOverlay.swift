import MediaCore
import SwiftUI

/// Our subtitle renderer: the active cues from `CueIndex` at the engine's position (with the delay and the
/// two-tap skew), drawn in the chosen style. Downloaded tracks, embedded HLS renditions and OpenSubtitles all come
/// through here. `<i>` and `<b>` are honoured; top-positioned cues sit at the top.
struct SubtitleOverlay: View {
    let model: PlayerModel
    let landscape: Bool

    var body: some View {
        if let cues = model.cues {
            TimelineView(.periodic(from: .now, by: 0.1)) { _ in
                let active = cues.active(
                    atMs: model.engine.positionMs,
                    delayMs: model.subtitleDelayMs,
                    skew: model.subtitleSkew
                )
                GeometryReader { geometry in
                    SubtitleCanvas(
                        top: active.filter(\.top).map(\.text),
                        bottom: active.filter { !$0.top }.map(\.text),
                        style: model.settings.subtitleStyle,
                        size: geometry.size,
                        minimumBottom: bottomInset,
                        topInset: landscape ? 24 : 8
                    )
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .animation(.easeOut(duration: 0.2), value: model.controlsVisible)
        }
    }

    /// Lifted above the bottom bar while it shows.
    private var bottomInset: CGFloat {
        if model.controlsVisible {
            return landscape ? 120 : 48
        }
        return landscape ? 20 : 8
    }
}

/// Lines laid out like the overlay, for the overlay itself and the style preview.
struct SubtitleCanvas: View {
    let top: [String]
    let bottom: [String]
    let style: SubtitleStyle
    let size: CGSize
    var minimumBottom: CGFloat = 8
    var topInset: CGFloat = 8

    var body: some View {
        let scale = min(max(size.width / 800, 0.6), 1.6)
        VStack {
            SubtitleLines(texts: top, style: style, scale: scale)
            Spacer(minLength: 0)
            SubtitleLines(texts: bottom, style: style, scale: scale)
        }
        .padding(.horizontal, 24)
        .padding(.top, topInset)
        .padding(.bottom, max(minimumBottom, size.height * style.verticalOffset))
        .frame(width: size.width, height: size.height)
    }
}

/// Cue texts joined into one centred block in the subtitle style.
struct SubtitleLines: View {
    let texts: [String]
    let style: SubtitleStyle
    let scale: CGFloat

    var body: some View {
        if !texts.isEmpty {
            let text = texts.map(SubtitleText.attributed).reduce(AttributedString()) { result, next in
                result.characters.isEmpty ? next : result + AttributedString("\n") + next
            }
            Text(text)
                .font(.system(size: style.size * scale, weight: style.weight.font))
                .multilineTextAlignment(.center)
                .foregroundStyle(style.color.color)
                .modifier(SubtitleEdgeStyle(edge: style.edge))
                .padding(.horizontal, style.backgroundOpacity > 0 ? 8 : 0)
                .padding(.vertical, style.backgroundOpacity > 0 ? 3 : 0)
                .background(
                    .black.opacity(style.backgroundOpacity),
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
        }
    }
}

private struct SubtitleEdgeStyle: ViewModifier {
    let edge: SubtitleEdge

    func body(content: Content) -> some View {
        switch edge {
        case .none:
            content
        case .soft:
            content.shadow(color: .black.opacity(0.85), radius: 2.5)
        case .outline:
            content
                .shadow(color: .black, radius: 0, x: 1, y: 1)
                .shadow(color: .black, radius: 0, x: -1, y: -1)
                .shadow(color: .black, radius: 0, x: 1, y: -1)
                .shadow(color: .black, radius: 0, x: -1, y: 1)
        case .shadow:
            content.shadow(color: .black.opacity(0.9), radius: 3, x: 2, y: 2)
        }
    }
}

/// Cue text with `<i>`/`<b>` turned into attributes.
enum SubtitleText {
    static func attributed(_ markup: String) -> AttributedString {
        var result = AttributedString()
        var italic = false
        var bold = false
        var rest = Substring(markup)
        while !rest.isEmpty {
            if let tag = leadingTag(rest) {
                switch tag.name {
                case "i": italic = !tag.closing
                case "b": bold = !tag.closing
                default: break
                }
                rest = rest.dropFirst(tag.length)
                continue
            }
            let end = rest.firstIndex(of: "<") ?? rest.endIndex
            let chunk = end == rest.startIndex ? rest.prefix(1) : rest[..<end]
            var piece = AttributedString(String(chunk))
            if italic || bold {
                piece.inlinePresentationIntent = italic && bold
                    ? [.emphasized, .stronglyEmphasized] : italic ? .emphasized : .stronglyEmphasized
            }
            result += piece
            rest = rest[chunk.endIndex...]
        }
        return result
    }

    private struct Tag {
        var name: String
        var closing: Bool
        var length: Int
    }

    private static func leadingTag(_ text: Substring) -> Tag? {
        for name in ["i", "b"] {
            if text.hasPrefix("<\(name)>") {
                return Tag(name: name, closing: false, length: 3)
            }
            if text.hasPrefix("</\(name)>") {
                return Tag(name: name, closing: true, length: 4)
            }
        }
        return nil
    }
}
