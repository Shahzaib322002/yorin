import SwiftUI

/// A small capsule naming the runtime a source runs on ("JS", "Aidoku").
struct RuntimeTag: View {
    let label: String

    @Environment(\.palette) private var palette

    init(runtime: SourceRuntimeKind) {
        label = runtime.rawValue
    }

    init(label: String) {
        self.label = label
    }

    var body: some View {
        Text(label)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(palette.readableAccent(on: palette.background))
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(palette.primary.opacity(0.14), in: Capsule())
            .accessibilityLabel("\(label) source")
    }
}

/// Aidoku's content-rating badge: "18+" for mostly adult sources, a quieter "NSFW" for sources
/// with some adult content.
struct NSFWBadge: View {
    /// Mostly adult content; otherwise some.
    var strong = true

    var body: some View {
        Text(strong ? "18+" : "NSFW")
            .font(.caption2.weight(.bold))
            .foregroundStyle(strong ? Color.white : Color.red)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(strong ? Color.red : Color.red.opacity(0.14), in: Capsule())
            .accessibilityLabel(strong ? "Adult content" : "Contains adult content")
    }
}

/// The title line of a source row: name, then its badges.
struct SourceTitle: View {
    let name: String
    var runtime: String?
    var isNSFW = false
    var containsNSFW = false

    var body: some View {
        HStack(spacing: 6) {
            Text(name).adaptiveLineLimit(1)
            if isNSFW || containsNSFW {
                NSFWBadge(strong: isNSFW)
            }
            if let runtime {
                RuntimeTag(label: runtime)
            }
        }
    }
}

/// The second line of a source row: its language and the repository it was installed from.
struct SourceOriginLine: View {
    let language: String
    let origin: String?

    var body: some View {
        HStack(spacing: 4) {
            Text(language)
            if let origin {
                Text("·")
                Image(systemName: "shippingbox").imageScale(.small)
                Text(origin).adaptiveLineLimit(1)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
    }
}

/// A section header with its item count on the right, as a quiet pill.
struct CountedHeader: View {
    let title: String
    let count: Int

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
            Text(count, format: .number)
                .font(.caption2.weight(.semibold).monospacedDigit())
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(.quaternary, in: Capsule())
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), \(count)")
    }
}
