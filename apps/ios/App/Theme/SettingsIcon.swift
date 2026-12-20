import SwiftUI

/// The iOS Settings look: a white symbol on a small rounded square of its own colour.
struct SettingsIcon: View {
    let systemImage: String
    let color: Color
    var size: CGFloat = 29

    /// `asset:<name>` draws a template image from the asset catalogue (a brand mark such as Discord's), anything
    /// else an SF Symbol.
    static let assetPrefix = "asset:"

    var body: some View {
        icon
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
            .accessibilityHidden(true)
    }

    @ViewBuilder private var icon: some View {
        if systemImage.hasPrefix(Self.assetPrefix) {
            Image(String(systemImage.dropFirst(Self.assetPrefix.count)))
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: size * 0.62, height: size * 0.62)
        } else {
            Image(systemName: systemImage)
                .font(.system(size: size * 0.55, weight: .semibold))
        }
    }
}

/// A row label with a `SettingsIcon`, as in the iOS Settings app.
struct SettingsLabel: View {
    let title: String
    var subtitle: String?
    let systemImage: String
    let color: Color

    init(_ title: String, subtitle: String? = nil, systemImage: String, color: Color) {
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.color = color
    }

    var body: some View {
        HStack(spacing: 14) {
            SettingsIcon(systemImage: systemImage, color: color)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                if let subtitle {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}
