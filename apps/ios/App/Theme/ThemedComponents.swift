import SwiftUI

// Building blocks shared by the settings, stats and downloads pages, so they look alike: list
// rows and cards in the theme's card colour, compact section headers and big stat numbers.

extension View {
    /// Fills list rows with the theme's card colour (as the details page's chapter list), so
    /// grouped lists stand out from every theme's background, dark ones included. Apply it to
    /// a `Section` or a row.
    func themedRows() -> some View {
        modifier(ThemedRowBackground())
    }

    /// A rounded card in the theme's card colour around arbitrary content.
    func themedCard(padding: CGFloat = 16, cornerRadius: CGFloat = 16) -> some View {
        modifier(ThemedCard(padding: padding, cornerRadius: cornerRadius))
    }
}

private struct ThemedRowBackground: ViewModifier {
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content.listRowBackground(palette.card(dark: colorScheme == .dark))
    }
}

private struct ThemedCard: ViewModifier {
    let padding: CGFloat
    let cornerRadius: CGFloat

    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                palette.card(dark: colorScheme == .dark),
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
    }
}

/// A section title above a card, in the style of grouped list headers.
struct CardHeader: View {
    let title: String
    var systemImage: String?

    init(_ title: String, systemImage: String? = nil) {
        self.title = title
        self.systemImage = systemImage
    }

    var body: some View {
        HStack(spacing: 6) {
            if let systemImage {
                Image(systemName: systemImage)
            }
            Text(title)
        }
        .font(.footnote.weight(.semibold))
        .foregroundStyle(.secondary)
        .textCase(.uppercase)
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityAddTraits(.isHeader)
    }
}

/// A big number with a label and an icon, for stats and summaries.
struct StatTile: View {
    let title: String
    let value: String
    let systemImage: String
    let color: Color
    var detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingsIcon(systemImage: systemImage, color: color, size: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(value)
                    .font(.title2.weight(.bold).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(title).font(.subheadline).foregroundStyle(.secondary).adaptiveLineLimit(1)
                if let detail {
                    Text(detail).font(.caption).foregroundStyle(.secondary).adaptiveLineLimit(1)
                }
            }
        }
        .themedCard(padding: 14)
        .accessibilityElement(children: .combine)
    }
}

/// Byte counts as the Files app shows them.
func formattedSize(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}
