import SwiftUI

/// The iOS Settings look: a white symbol on a small rounded square of its own colour.
struct SettingsIcon: View {
    let systemImage: String
    let color: Color
    var size: CGFloat = 29

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: size * 0.55, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
            .accessibilityHidden(true)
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
