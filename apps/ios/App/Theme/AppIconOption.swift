import SwiftUI
import UIKit

/// The home screen icons. The default is the primary icon, Crescent O (`YorinIcon`); the others are
/// alternate icon sets listed in `ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES` (project.yml), the
/// same in both builds, so an icon picked before the rename stays picked.
enum AppIconOption: String, Identifiable, CaseIterable {
    case yorin = "Yorin"
    case shiori = "Shiori"
    case dark = "Default"
    case light = "Light"
    case blue = "Blue"
    case classic = "Classic"

    var id: String {
        rawValue
    }

    /// The icons both builds offer, the primary first.
    static var available: [AppIconOption] {
        allCases
    }

    /// The primary icon (`ASSETCATALOG_COMPILER_APPICON_NAME`).
    static var primary: AppIconOption {
        .yorin
    }

    var title: String {
        switch self {
        case .yorin: "Yorin"
        case .shiori: "Shiori"
        case .dark: "Tachiyomi"
        case .light: "Light"
        case .blue: "Blue"
        case .classic: "Classic"
        }
    }

    /// The alternate icon set's name, `nil` for the primary icon.
    var alternateName: String? {
        switch self {
        case .yorin: nil
        case .shiori: "ShioriIcon"
        case .dark: "AppIcon"
        default: "AppIcon\(rawValue)"
        }
    }

    /// A small copy of the icon in the asset catalog; iOS can't hand back an icon set as an image.
    var previewImage: String {
        "IconPreview\(rawValue)"
    }

    init(alternateName: String?) {
        self = Self.available.first { $0.alternateName == alternateName } ?? Self.primary
    }
}

/// A grid of icon previews; tapping one switches the home screen icon.
struct AppIconPicker: View {
    @State private var selection = AppIconOption(alternateName: UIApplication.shared.alternateIconName)
    @State private var error: String?
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("App icon").font(.subheadline).foregroundStyle(.secondary)
            // Three to a row, so six icons fit on a phone.
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 3), spacing: 12) {
                ForEach(AppIconOption.available) { option in
                    Button { select(option) } label: {
                        VStack(spacing: 6) {
                            Image(option.previewImage)
                                .resizable()
                                .frame(width: 60, height: 60)
                                .clipShape(RoundedRectangle(cornerRadius: 13.5, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 13.5, style: .continuous)
                                        .strokeBorder(Color.secondary.opacity(0.3), lineWidth: 0.5)
                                )
                                .padding(3)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .strokeBorder(option == selection ? palette.primary : .clear, lineWidth: 2.5)
                                )
                            Text(option.title)
                                .font(.caption2)
                                .foregroundStyle(option == selection ? palette.primary : Color.primary)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(option.title) app icon")
                    .accessibilityAddTraits(option == selection ? .isSelected : [])
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
            if let error {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        }
    }

    private func select(_ option: AppIconOption) {
        guard option != selection, UIApplication.shared.supportsAlternateIcons else { return }
        let previous = selection
        selection = option
        Task {
            do {
                try await UIApplication.shared.setAlternateIconName(option.alternateName)
                error = nil
            } catch {
                selection = previous
                self.error = error.localizedDescription
            }
        }
    }
}
