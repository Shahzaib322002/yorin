import SwiftUI

/// J2K's Appearance settings: app theme (separate light and dark choices), night mode and
/// pure black dark mode, plus the iOS home screen icon.
struct AppearanceSettingsView: View {
    @Environment(AppPreferences.self) private var preferences

    var body: some View {
        @Bindable var preferences = preferences
        Form {
            Section {
                Picker("Mode", selection: $preferences.nightMode) {
                    ForEach(AppPreferences.NightMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            Section("Light theme") {
                ThemeGrid(dark: false, selection: $preferences.lightTheme)
            }
            .themedRows()
            Section {
                ThemeGrid(dark: true, selection: $preferences.darkTheme)
                Toggle("Pure black dark mode", isOn: $preferences.amoledDark)
            } header: {
                Text("Dark theme")
            } footer: {
                Text("Pure black saves battery on OLED screens.")
            }
            .themedRows()
            Section {
                NavigationLink("Title pages") { TitlePagesSettingsView() }
            } footer: {
                Text("The button bar, the top right and the \u{22EF} menu of the manga, anime, movie and book pages.")
            }
            .themedRows()
            // Yorin Nightly has its one icon, no alternates.
            if !Brand.isNightly {
                Section {
                    AppIconPicker()
                }
                .themedRows()
            }
        }
        .navigationTitle("Appearance")
        .navigationBarTitleDisplayMode(.inline)
        .themedBackground()
    }
}

/// Every theme as a miniature screen, in a grid that wraps to the width instead of scrolling.
/// Also the theme step of the welcome screens.
struct ThemeGrid: View {
    let dark: Bool
    @Binding var selection: AppTheme

    private let columns = [GridItem(.adaptive(minimum: 76, maximum: 110), spacing: 12, alignment: .top)]

    var body: some View {
        LazyVGrid(columns: columns, spacing: 14) {
            ForEach(AppTheme.allCases.filter { !dark || $0.hasDarkVariant }) { theme in
                Button {
                    withAnimation(.snappy(duration: 0.2)) { selection = theme }
                } label: {
                    ThemePreview(theme: theme, dark: dark, selected: theme == selection)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(dark ? theme.darkName : theme.lightName)
                .accessibilityAddTraits(theme == selection ? .isSelected : [])
            }
        }
        .padding(.vertical, 8)
    }
}

/// A miniature screen in a theme's colours: a title, two rows of covers and a tab bar with the
/// accent, like the previews in J2K's theme picker.
private struct ThemePreview: View {
    let theme: AppTheme
    let dark: Bool
    let selected: Bool

    var body: some View {
        let palette = theme.palette(dark: dark)
        VStack(spacing: 6) {
            VStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(palette.onSurface.opacity(0.75))
                    .frame(width: 30, height: 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                ForEach(0 ..< 2, id: \.self) { _ in
                    HStack(spacing: 4) {
                        ForEach(0 ..< 3, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 3)
                                .fill(palette.card(dark: dark && theme.hasDarkVariant))
                                .aspectRatio(2 / 3, contentMode: .fit)
                        }
                    }
                }
                Spacer(minLength: 0)
                HStack {
                    Circle().fill(palette.primary).frame(width: 7, height: 7)
                    Spacer()
                    Circle().fill(palette.onSurface.opacity(0.35)).frame(width: 7, height: 7)
                    Spacer()
                    Circle().fill(palette.onSurface.opacity(0.35)).frame(width: 7, height: 7)
                }
                .padding(.horizontal, 6)
            }
            .padding(7)
            .aspectRatio(0.62, contentMode: .fit)
            .background(palette.background)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.secondary.opacity(0.25), lineWidth: 0.5)
            )
            .padding(3)
            .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(selected ? palette.primary : .clear, lineWidth: 2.5)
            )
            .overlay(alignment: .bottomTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.body)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(palette.onPrimary, palette.primary)
                        .offset(x: 4, y: 4)
                }
            }
            Text(dark ? theme.darkName : theme.lightName)
                .font(.caption2.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color.primary : .secondary)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
        .contentShape(Rectangle())
    }
}

/// J2K's About screen, reduced to what applies here, with the Yorin icon, wordmark and tagline on top.
struct AboutView: View {
    var body: some View {
        List {
            Section {
                VStack(spacing: 10) {
                    YorinIcon(size: 84)
                        .shadow(color: .black.opacity(0.15), radius: 8, y: 4)
                    YorinWordmark(height: 34)
                        .padding(.top, 4)
                        .accessibilityAddTraits(.isHeader)
                    // The friends build's "Yorin Friends": the wordmark says Yorin, this the rest.
                    if Brand.name != Brand.brandName {
                        Text(Brand.name).font(.headline)
                    }
                    Text(Brand.tagline).font(.subheadline.italic()).foregroundStyle(.secondary)
                    Text("Version \(Bundle.main.versionWithBuild)").font(.footnote).foregroundStyle(.tertiary)
                    if let label = Brand.nightlyLabel {
                        Text("Nightly \(label)").font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .listRowBackground(Color.clear)
            }
            Section {
                link(
                    "Source code",
                    systemImage: "chevron.left.forwardslash.chevron.right",
                    color: .gray,
                    url: "https://github.com/yorinapp/yorin"
                )
                NavigationLink {
                    ContributorsView()
                } label: {
                    SettingsLabel("Contributors", systemImage: "person.2.fill", color: .teal)
                }
                link(
                    "Discord",
                    systemImage: SettingsIcon.assetPrefix + "DiscordMark",
                    color: Color(red: 0.345, green: 0.396, blue: 0.949),
                    url: "https://discord.gg/T8rUAeHfu2"
                )
                link(
                    "Help",
                    systemImage: "questionmark",
                    color: .blue,
                    url: "https://yorin.app/#faq"
                )
                if Brand.isNightly {
                    link(
                        "Report a nightly bug",
                        systemImage: "ladybug.fill",
                        color: .orange,
                        url: Brand.nightlyBugReport.absoluteString
                    )
                }
            } footer: {
                Text(
                    "A personal iOS port of TachiyomiJ2K. Not affiliated with Tachiyomi, Mihon, TachiyomiJ2K, "
                        + "Keiyoushi or Aidoku."
                )
            }
            .themedRows()
            AppUpdateSettingsSection()
            Section {
                Button {
                    WhatsNew.shared.present()
                } label: {
                    SettingsLabel("What's new", systemImage: "gift.fill", color: .pink)
                        .foregroundStyle(.primary)
                }
                Button {
                    Onboarding.shared.present()
                } label: {
                    SettingsLabel("Show welcome screens again", systemImage: "sparkles", color: .orange)
                        .foregroundStyle(.primary)
                }
            }
            .themedRows()
        }
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
        .themedBackground()
    }

    @ViewBuilder
    private func link(_ title: String, systemImage: String, color: Color, url: String) -> some View {
        if let destination = URL(string: url) {
            Link(destination: destination) {
                HStack {
                    SettingsLabel(title, systemImage: systemImage, color: color).foregroundStyle(.primary)
                    Spacer()
                    Image(systemName: "arrow.up.right").font(.footnote).foregroundStyle(.tertiary)
                }
            }
        }
    }
}
