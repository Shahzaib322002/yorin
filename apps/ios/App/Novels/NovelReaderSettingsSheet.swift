// swiftlint:disable file_length
import MangaData
import SwiftUI
import UniformTypeIdentifiers

/// The groups of the settings sheet, the same on every app and in the same order.
enum NovelSettingsSection: String, CaseIterable, Identifiable {
    case text, page, turning, status, colours, content, reading, profiles

    var id: String {
        rawValue
    }

    var title: LocalizedStringKey {
        switch self {
        case .text: "Text"
        case .page: "Page"
        case .turning: "Turning"
        case .status: "Status"
        case .colours: "Colours"
        case .content: "Content"
        case .reading: "Reading"
        case .profiles: "Profiles"
        }
    }

    /// The stored keys "Reset this section" puts back to their defaults.
    var keys: Set<String> {
        switch self {
        case .text:
            [
                "font",
                "fontSize",
                "fontWeight",
                "lineSpacing",
                "paragraphSpacing",
                "paragraphIndent",
                "letterSpacing",
                "wordSpacing",
                "align",
                "hyphenate",
                "smartQuotes",
            ]
        case .page: ["marginH", "marginV", "maxWidth", "columns", "mode"]
        case .turning: ["pageTurn", "pageTurnSpeed", "tapZones", "tapGrid", "invertTaps"]
        case .status:
            [
                "showHeader", "showFooter", "headerLeft", "headerCentre", "headerRight", "footerLeft", "footerCentre",
                "footerRight",
            ]
        case .colours: ["theme", "customBg", "customFg", "customLink", "dim", "followSystem", "dayTheme", "nightTheme"]
        case .content: ["images", "publisherStyles", "chapterTitle", "dropCap"]
        case .reading:
            [
                "status",
                "clock",
                "battery",
                "header",
                "keepAwake",
                "autoScroll",
                "autoPageSeconds",
                "ttsRate",
                "ttsVoice",
            ]
        case .profiles: []
        }
    }
}

/// The settings sheet (`Aa`): a live preview line on top, then Text, Page, Colours, Content, Reading and Profiles,
/// each with sliders that show their value, steppers for sizes and "Reset this section".
struct NovelReaderSettingsSheet: View {
    @Binding var settings: NovelReaderSettings
    @Binding var perTitle: Bool
    @Binding var profiles: [NovelReaderProfile]
    let systemDark: Bool
    var initialSection = NovelSettingsSection.text
    /// The title has chapters of its own book (EPUB), so `auto` means on for the drop cap, justified text and quotes.
    var isBook = false
    var onProfilesChanged: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @State fileprivate var section = NovelSettingsSection.text
    @State fileprivate var importingFont = false
    @State fileprivate var fontError: String?
    @State fileprivate var namingProfile = false
    @State fileprivate var profileName = ""
    @State fileprivate var customFont = NovelCustomFont.current

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                NovelSettingsPreview(settings: settings, systemDark: systemDark, isBook: isBook)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                sectionPicker
                    .padding(.vertical, 8)
                Form {
                    switch section {
                    case .text: textSection
                    case .page: pageSection
                    case .turning: turningSection
                    case .status: statusSection
                    case .colours: coloursSection
                    case .content: contentSection
                    case .reading: readingSection
                    case .profiles: profilesSection
                    }
                    if section != .profiles {
                        Section {
                            Button("Reset this section", role: .destructive) { reset(section) }
                                .frame(minHeight: 44)
                        }
                        .themedRows()
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .themedBackground()
            .navigationTitle("Reading")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear { section = initialSection }
        .fileImporter(isPresented: $importingFont, allowedContentTypes: Self.fontTypes) { result in
            do {
                let imported = try NovelCustomFont.importFont(from: result.get())
                customFont = imported
                settings.customFontName = imported.family
                settings.font = "custom"
            } catch {
                fontError = error.localizedDescription
            }
        }
        .alert(
            "Couldn't import the font",
            isPresented: Binding(get: { fontError != nil }, set: { _ in fontError = nil })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(fontError ?? "")
        }
        .alert("Save as a profile", isPresented: $namingProfile) {
            TextField("Name", text: $profileName)
            Button("Save") { saveProfile() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("A profile keeps all of these settings, so one tap brings them back.")
        }
    }

    fileprivate static let fontTypes: [UTType] = [.font] + ["ttf", "otf", "woff", "woff2"]
        .compactMap { UTType(filenameExtension: $0) }

    fileprivate func reset(_ section: NovelSettingsSection) {
        let defaults = NovelReaderSettings().dictionary.filter { section.keys.contains($0.key) }
        settings.apply(defaults)
    }

    private var sectionPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(NovelSettingsSection.allCases) { item in
                    Button {
                        section = item
                    } label: {
                        Text(item.title)
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14)
                            .frame(minHeight: 44)
                            .background(
                                section == item ? Color.novelsAccent : Color.secondary.opacity(0.15),
                                in: Capsule()
                            )
                            .foregroundStyle(section == item ? Color.novelsOnAccent : Color.primary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(section == item ? [.isSelected] : [])
                }
            }
            .padding(.horizontal, 16)
        }
    }

    // MARK: Helpers

    func valueLabel(_ title: LocalizedStringKey, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).monospacedDigit().foregroundStyle(Color.novelsMuted)
        }
    }

    fileprivate func slider(
        _ title: LocalizedStringKey,
        _ value: Binding<Double>,
        _ range: ClosedRange<Double>,
        _ step: Double,
        _ format: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            valueLabel(title, String(format: format, value.wrappedValue))
            Slider(value: value, in: range, step: step)
                .tint(Color.novelsAccent)
                .accessibilityLabel(Text(title))
                .accessibilityValue(String(format: format, value.wrappedValue))
        }
    }

    fileprivate func intBinding(_ path: WritableKeyPath<NovelReaderSettings, Int>) -> Binding<Double> {
        Binding(get: { Double(settings[keyPath: path]) }, set: { settings[keyPath: path] = Int($0.rounded()) })
    }

    fileprivate func colourBinding(_ path: WritableKeyPath<NovelReaderSettings, String>) -> Binding<Color> {
        Binding(get: { Color(hexString: settings[keyPath: path]) }, set: { settings[keyPath: path] = $0.hexString })
    }
}

extension NovelReaderSettingsSheet {
    // MARK: Text

    @ViewBuilder
    private var textSection: some View {
        Section("Font") {
            Picker("Font", selection: $settings.font) {
                Text("Newsreader").tag("newsreader")
                Text("Atkinson Hyperlegible").tag("atkinson")
                Text("System serif").tag("system-serif")
                Text("System sans").tag("system-sans")
                if customFont != nil {
                    Text(customFont?.family ?? "Custom").tag("custom")
                }
            }
            Button("Import a font…") { importingFont = true }
                .frame(minHeight: 44)
            if customFont != nil {
                Button("Remove \(customFont?.family ?? "the font")", role: .destructive) {
                    NovelCustomFont.remove()
                    customFont = nil
                    settings.customFontName = ""
                    if settings.font == "custom" {
                        settings.font = "newsreader"
                    }
                }
                .frame(minHeight: 44)
            }
        }
        .themedRows()
        Section {
            Stepper(value: $settings.fontSize, in: 12 ... 40) {
                valueLabel("Size", "\(settings.fontSize) px")
            }
            .accessibilityValue("\(settings.fontSize) pixels")
            Stepper(value: $settings.fontWeight, in: 300 ... 700, step: 100) {
                valueLabel("Weight", "\(settings.fontWeight)")
            }
            .accessibilityValue("\(settings.fontWeight)")
            slider("Line spacing", $settings.lineSpacing, 1 ... 2.5, 0.05, "%.2f")
            slider("Paragraph spacing", $settings.paragraphSpacing, 0 ... 2, 0.1, "%.1f em")
            slider("Paragraph indent", $settings.paragraphIndent, 0 ... 3, 0.1, "%.1f em")
            slider("Letter spacing", $settings.letterSpacing, -0.05 ... 0.2, 0.01, "%.2f em")
            slider("Word spacing", $settings.wordSpacing, 0 ... 0.5, 0.01, "%.2f em")
        }
        .themedRows()
        Section {
            Picker("Alignment", selection: $settings.align) {
                Text("Auto").tag("auto")
                Text("Left").tag("start")
                Text("Justified").tag("justify")
            }
            .pickerStyle(.segmented)
            Toggle("Hyphenate", isOn: $settings.hyphenate)
                .frame(minHeight: 44)
            Picker("Smart quotes", selection: $settings.smartQuotes) {
                Text("Auto").tag("auto")
                Text("On").tag("on")
                Text("Off").tag("off")
            }
            .pickerStyle(.segmented)
        }
        .themedRows()
    }

    // MARK: Page

    @ViewBuilder
    private var pageSection: some View {
        Section("Margins") {
            slider("Side margins", intBinding(\.marginH), 0 ... 160, 4, "%.0f px")
            slider("Top and bottom margins", intBinding(\.marginV), 0 ... 120, 4, "%.0f px")
            Toggle("Limit the line length", isOn: Binding(
                get: { settings.maxWidth > 0 },
                set: { settings.maxWidth = $0 ? 70 : 0 }
            ))
            .frame(minHeight: 44)
            if settings.maxWidth > 0 {
                slider("Line length", intBinding(\.maxWidth), 40 ... 120, 5, "%.0f characters")
            }
        }
        .themedRows()
        Section {
            Picker("Mode", selection: $settings.mode) {
                Text("Paged").tag("paged")
                Text("Scroll").tag("scroll")
            }
            .pickerStyle(.segmented)
            Picker("Columns", selection: $settings.columns) {
                Text("1").tag("1")
                Text("2").tag("2")
                Text("Auto").tag("auto")
            }
            .pickerStyle(.segmented)
            .disabled(settings.mode == "scroll")
        } footer: {
            Text(
                "Columns apply to paged mode. Auto columns show two pages "
                    + "side by side on a wide screen."
            )
        }
        .themedRows()
    }

    // MARK: Turning

    private static let turnKinds: [(id: String, title: LocalizedStringKey)] = [
        ("none", "None"), ("slide", "Slide"), ("cover", "Cover"), ("fade", "Fade"), ("curl", "Curl"),
        ("scroll", "Scroll"),
    ]

    private static let tapPresets: [(id: String, title: LocalizedStringKey)] = [
        ("edges", "Left / right"), ("sides", "Wide sides"), ("bottom", "Bottom half"), ("grid", "3 \u{D7} 3 grid"),
        ("off", "Off"),
    ]

    private static func tapName(_ action: String) -> String {
        switch action {
        case "prev": String(localized: "Back")
        case "next": String(localized: "Next")
        case "menu": String(localized: "Menu")
        case "bookmark": String(localized: "Bookmark")
        default: String(localized: "Nothing")
        }
    }

    @ViewBuilder
    private var turningSection: some View {
        Section {
            Picker("Page turn", selection: $settings.pageTurn) {
                ForEach(Self.turnKinds, id: \.id) { Text($0.title).tag($0.id) }
            }
            Picker("Speed", selection: $settings.pageTurnSpeed) {
                Text("Fast").tag("fast")
                Text("Normal").tag("normal")
                Text("Slow").tag("slow")
            }
            .pickerStyle(.segmented)
        } footer: {
            Text("Scroll mode and Reduce Motion turn without an animation. Curl falls back to slide without 3D.")
        }
        .themedRows()
        Section {
            Picker("Tap zones", selection: $settings.tapZones) {
                ForEach(Self.tapPresets, id: \.id) { Text($0.title).tag($0.id) }
            }
            let cells = NovelReaderTurning.presetCells(zones: settings.tapZones, grid: settings.tapGrid)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                ForEach(0 ..< 9, id: \.self) { index in
                    Button {
                        settings.tapGrid = NovelReaderTurning.cycle(cells, cell: index)
                        settings.tapZones = "grid"
                    } label: {
                        Text(Self.tapName(cells[index]))
                            .font(.footnote.weight(.semibold))
                            .minimumScaleFactor(0.7)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(
                                cells[index] == "menu" ? Color.novelsAccent.opacity(0.3) : Color.secondary
                                    .opacity(0.14),
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Row \(index / 3 + 1), column \(index % 3 + 1): \(Self.tapName(cells[index]))")
                    .accessibilityHint("Changes what this part of the page does")
                }
            }
            .padding(.vertical, 4)
            Toggle("Swap left and right taps", isOn: $settings.invertTaps).frame(minHeight: 44)
        } header: {
            Text("Taps")
        } footer: {
            Text("Tap a cell to change what it does; the menu cell shows or hides the bars.")
        }
        .themedRows()
    }

    // MARK: Status

    private static let statusTitles: [(id: String, title: LocalizedStringKey)] = [
        ("none", "Nothing"), ("chapterTitle", "Chapter title"), ("bookTitle", "Book title"),
        ("pageChapter", "Page in chapter"), ("pageBook", "Page in book"), ("percentBook", "Percent of book"),
        ("percentChapter", "Percent of chapter"), ("timeLeftChapter", "Time left in chapter"),
        ("timeLeftBook", "Time left in book"), ("clock", "Clock"), ("battery", "Battery"),
    ]

    @ViewBuilder
    private var statusSection: some View {
        Section {
            Toggle("Header", isOn: $settings.showHeader).frame(minHeight: 44)
            Toggle("Footer", isOn: $settings.showFooter).frame(minHeight: 44)
            statusPreview
        } footer: {
            Text(
                "Page numbers of a book are estimated from your font, size and margins. Scroll mode shows the same "
                    + "bars quietly over the text."
            )
        }
        .themedRows()
        Section("Header") {
            slotPicker("Left", $settings.headerLeft)
            slotPicker("Centre", $settings.headerCentre)
            slotPicker("Right", $settings.headerRight)
        }
        .themedRows()
        Section("Footer") {
            slotPicker("Left", $settings.footerLeft)
            slotPicker("Centre", $settings.footerCentre)
            slotPicker("Right", $settings.footerRight)
        }
        .themedRows()
    }

    private func slotPicker(_ title: LocalizedStringKey, _ selection: Binding<String>) -> some View {
        Picker(title, selection: selection) {
            ForEach(Self.statusTitles, id: \.id) { Text($0.title).tag($0.id) }
        }
    }

    /// A miniature page with the three slots of each bar.
    private var statusPreview: some View {
        let palette = NovelReaderPalette(settings: settings, systemDark: systemDark)
        func bar(_ items: [String], on: Bool) -> some View {
            HStack {
                Text(NovelReaderTurning.sample(of: items[0]))
                Spacer()
                Text(NovelReaderTurning.sample(of: items[1]))
                Spacer()
                Text(NovelReaderTurning.sample(of: items[2]))
            }
            .font(.caption2)
            .lineLimit(1)
            .foregroundStyle(palette.text.opacity(on ? 0.6 : 0.15))
        }
        return VStack(spacing: 8) {
            bar([settings.headerLeft, settings.headerCentre, settings.headerRight], on: settings.showHeader)
            ForEach(0 ..< 4, id: \.self) { _ in
                Capsule().fill(palette.text.opacity(0.18)).frame(height: 4)
            }
            bar([settings.footerLeft, settings.footerCentre, settings.footerRight], on: settings.showFooter)
        }
        .padding(12)
        .background(palette.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.15)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview of the header and footer")
    }

    // MARK: Colours

    fileprivate static let themeChoices: [(id: String, title: LocalizedStringKey)] = [
        ("paper", "Paper"), ("sepia", "Sepia"), ("night", "Night"), ("black", "Black"), ("custom", "Custom"),
    ]

    @ViewBuilder
    private var coloursSection: some View {
        Section("Theme") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(Self.themeChoices, id: \.id) { choice in
                        themeSwatch(choice.id, choice.title)
                    }
                }
                .padding(.vertical, 4)
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
            if settings.theme == "custom" {
                ColorPicker("Background", selection: colourBinding(\.customBg), supportsOpacity: false)
                    .frame(minHeight: 44)
                ColorPicker("Text", selection: colourBinding(\.customFg), supportsOpacity: false)
                    .frame(minHeight: 44)
                ColorPicker("Links", selection: colourBinding(\.customLink), supportsOpacity: false)
                    .frame(minHeight: 44)
                if settings.customContrastIsLow {
                    Label {
                        Text(
                            "Text or links are below 4.5:1 against the background, so Yorin darkens or lightens "
                                + "them to keep them readable."
                        )
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                    .font(.footnote)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .themedRows()
        Section {
            Toggle("Follow system light/dark", isOn: $settings.followSystem)
                .frame(minHeight: 44)
            if settings.followSystem {
                Picker("Light appearance", selection: $settings.dayTheme) {
                    ForEach(Self.themeChoices, id: \.id) { Text($0.title).tag($0.id) }
                }
                Picker("Dark appearance", selection: $settings.nightTheme) {
                    ForEach(Self.themeChoices, id: \.id) { Text($0.title).tag($0.id) }
                }
            }
            slider("Dim", intBinding(\.dim), 0 ... 60, 5, "%.0f %%")
        } footer: {
            Text("Dim darkens the page for night reading below the screen's lowest brightness.")
        }
        .themedRows()
    }

    private func themeSwatch(_ id: String, _ title: LocalizedStringKey) -> some View {
        let colours = settings.colours(of: id)
        let shown = settings.effectiveTheme(systemDark: systemDark) == id
        return Button {
            settings.theme = id
            settings.followSystem = false
        } label: {
            Text(title)
                .font(.system(.footnote, design: .serif, weight: .semibold))
                .padding(.horizontal, 14)
                .frame(minWidth: 72, minHeight: 44)
                .background(Color(hexString: colours.bg), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .foregroundStyle(Color(hexString: colours.fg))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(shown ? Color.accentColor : Color.primary.opacity(0.2), lineWidth: shown ? 3 : 1)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title) + Text(" theme"))
        .accessibilityAddTraits(shown ? [.isSelected] : [])
    }

    // MARK: Content

    private var contentSection: some View {
        Section {
            Picker("Images", selection: $settings.images) {
                Text("Show").tag("show")
                Text("Hide").tag("hide")
            }
            .pickerStyle(.segmented)
            Toggle("Use the book's own styles", isOn: Binding(
                get: { settings.publisherStyles == "on" },
                set: { settings.publisherStyles = $0 ? "on" : "off" }
            ))
            .frame(minHeight: 44)
            Toggle("Chapter title at the top", isOn: $settings.chapterTitle)
                .frame(minHeight: 44)
            Picker("Drop cap", selection: $settings.dropCap) {
                Text("Auto").tag("auto")
                Text("On").tag("on")
                Text("Off").tag("off")
            }
            .pickerStyle(.segmented)
        } footer: {
            Text(
                "The book's own styles apply to EPUB books only. Off, Yorin's typography wins. Auto turns the drop "
                    + "cap on for books and off for web novels."
            )
        }
        .themedRows()
    }

    // MARK: Reading

    @ViewBuilder
    private var readingSection: some View {
        Section("Status") {
            Picker("Show", selection: $settings.status) {
                Text("Nothing").tag("none")
                Text("Percent").tag("percent")
                Text("Page").tag("page")
                Text("Time left").tag("timeLeft")
            }
            Toggle("Clock", isOn: $settings.clock).frame(minHeight: 44)
            Toggle("Battery", isOn: $settings.battery).frame(minHeight: 44)
            Toggle("Chapter title bar", isOn: $settings.header).frame(minHeight: 44)
        }
        .themedRows()
        Section("Controls") {
            Toggle("Keep the screen on", isOn: $settings.keepAwake).frame(minHeight: 44)
        }
        .themedRows()
        Section {
            if settings.mode == "scroll" {
                slider("Auto-scroll speed", intBinding(\.autoScroll), 0 ... 10, 1, "%.0f")
            } else {
                Stepper(value: $settings.autoPageSeconds, in: 5 ... 120, step: 5) {
                    valueLabel("Seconds per page", "\(settings.autoPageSeconds) s")
                }
                .accessibilityValue("\(settings.autoPageSeconds) seconds")
                slider("Auto-scroll speed", intBinding(\.autoScroll), 0 ... 10, 1, "%.0f")
            }
        } header: {
            Text("Auto-scroll")
        } footer: {
            Text("Start it from the reader's bar. Paged mode turns the page every few seconds; speed 0 is off.")
        }
        .themedRows()
        Section {
            slider("Speed", $settings.ttsRate, 0.5 ... 2, 0.05, "%.2f×")
            Picker("Voice", selection: $settings.ttsVoice) {
                Text("System default").tag("")
                ForEach(voices, id: \.id) { voice in
                    Text("\(voice.name) (\(voice.language))").tag(voice.id)
                }
            }
        } header: {
            Text("Read aloud")
        } footer: {
            Text(
                "Start it from the reader's bar. The sentence being read is highlighted and the chapters "
                    + "follow each other."
            )
        }
        .themedRows()
    }

    var voices: [NovelVoice] {
        NovelSpeaker.voices()
    }

    // MARK: Profiles

    @ViewBuilder
    private var profilesSection: some View {
        Section {
            if profiles.isEmpty {
                Text("No profiles yet.").foregroundStyle(Color.novelsMuted)
            }
            ForEach(profiles) { profile in
                Button {
                    var applied = profile.settings
                    applied.customFontName = settings.customFontName
                    if applied.font == "custom", customFont == nil {
                        applied.font = "newsreader"
                    }
                    settings = applied
                } label: {
                    HStack {
                        Text(profile.name).foregroundStyle(.primary)
                        Spacer()
                        Text("Apply").font(.footnote).foregroundStyle(Color.novelsMuted)
                    }
                    .frame(minHeight: 44)
                }
                .accessibilityLabel("Apply profile \(profile.name)")
                .swipeActions {
                    Button("Delete", role: .destructive) { delete(profile) }
                }
            }
            Button("Save the current settings as a profile…") {
                profileName = ""
                namingProfile = true
            }
            .disabled(profiles.count >= NovelReaderProfile.maxCount)
            .frame(minHeight: 44)
        } header: {
            Text("Profiles")
        } footer: {
            Text("Up to \(NovelReaderProfile.maxCount) profiles. Swipe a profile to delete it.")
        }
        .themedRows()
        Section {
            Toggle("Only for this title", isOn: $perTitle).frame(minHeight: 44)
            Button("Reset all settings", role: .destructive) {
                let custom = settings.customFontName
                settings = NovelReaderSettings()
                settings.customFontName = custom
            }
            .frame(minHeight: 44)
        } footer: {
            Text("Off: these settings apply to every novel.")
        }
        .themedRows()
    }

    private func delete(_ profile: NovelReaderProfile) {
        profiles.removeAll { $0.id == profile.id }
        onProfilesChanged()
    }

    private func saveProfile() {
        let name = NovelReaderProfile.cleanName(profileName)
        guard !name.isEmpty, profiles.count < NovelReaderProfile.maxCount else { return }
        let profile = NovelReaderProfile(name: name, settings: settings)
        if let index = profiles.firstIndex(where: { $0.id == profile.id }) {
            profiles[index] = profile
        } else {
            profiles.append(profile)
        }
        onProfilesChanged()
    }
}

/// The live preview: a miniature page (chapter opening, a paragraph with the drop cap, the running header and
/// footer) in the font, size, spacing and colours the settings describe.
private struct NovelSettingsPreview: View {
    let settings: NovelReaderSettings
    let systemDark: Bool
    let isBook: Bool

    var body: some View {
        let palette = NovelReaderPalette(settings: settings, systemDark: systemDark)
        let size = CGFloat(min(settings.fontSize, 26))
        let dropCap = settings.dropCap == "on" || (settings.dropCap == "auto" && isBook)
        let justified = settings.align == "justify" || (settings.align == "auto" && isBook)
        let paged = settings.mode == "paged"
        VStack(alignment: .leading, spacing: 6) {
            if paged, settings.showHeader {
                Text("Two Harbours").font(.caption2).foregroundStyle(palette.text.opacity(0.55)).lineLimit(1)
            }
            Text("FIVE").font(.system(size: 10, weight: .semibold, design: .serif)).tracking(2)
                .foregroundStyle(palette.text.opacity(0.6))
                .frame(maxWidth: .infinity)
            Text("A Letter")
                .font(.system(size: size * 1.1, weight: .semibold, design: .serif))
                .frame(maxWidth: .infinity)
            HStack(alignment: .top, spacing: 4) {
                if dropCap {
                    Text("T").font(font(size: size * 2.3)).foregroundStyle(palette.text)
                }
                Text(dropCap ? "here was a letter on the table, folded twice, and the lamp burned late."
                    : "There was a letter on the table, folded twice, and the lamp burned late.")
                    .font(font(size: size))
                    .tracking(CGFloat(settings.letterSpacing) * size)
                    .lineSpacing(max(0, CGFloat(settings.lineSpacing - 1.2) * size))
                    .multilineTextAlignment(justified ? .center : .leading)
                    .lineLimit(3)
            }
            if paged, settings.showFooter {
                Text("p. 4 of 12 \u{B7} 7 min left")
                    .font(.caption2)
                    .foregroundStyle(palette.text.opacity(0.55))
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .foregroundStyle(palette.text)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.black.opacity(Double(settings.dim) / 100))
                .allowsHitTesting(false)
        }
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.15)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview of the reading look")
    }

    private func font(size: CGFloat) -> Font {
        let weight: Font.Weight = switch settings.fontWeight {
        case ...300: .light
        case 400: .regular
        case 500: .medium
        case 600: .semibold
        default: .bold
        }
        switch settings.font {
        case "custom":
            if let family = NovelCustomFont.current?.family, UIFont.familyNames.contains(family) {
                return .custom(family, size: size).weight(weight)
            }
            return .system(size: size, weight: weight, design: .serif)
        case "system-sans", "atkinson": return .system(size: size, weight: weight, design: .default)
        default: return .system(size: size, weight: weight, design: .serif)
        }
    }
}
