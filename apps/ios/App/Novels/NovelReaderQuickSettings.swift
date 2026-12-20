import MangaData
import NovelCore
import SwiftUI

enum NovelQuickTab: String, CaseIterable, Identifiable {
    case reading, text, colours

    var id: String {
        rawValue
    }

    var title: LocalizedStringKey {
        switch self {
        case .reading: "Reading"
        case .text: "Text"
        case .colours: "Colours"
        }
    }
}

/// The quick settings over the page: mode, text size, theme and auto-scroll in one glass sheet, with the full
/// settings a tap away. Everything writes `NovelReaderSettings`, so the page follows as it changes.
struct NovelReaderQuickSettings: View {
    @Bindable var model: NovelReaderModel
    @Binding var tab: NovelQuickTab
    let onAll: () -> Void
    let onClose: () -> Void

    @State private var drag: CGFloat = 0

    var body: some View {
        // Scrolls when it is taller than the screen (large text sizes, landscape phones).
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }.scrollIndicators(.hidden)
        }
        .padding(.horizontal, 18)
        .padding(.top, 10)
        .padding(.bottom, 22)
        .frame(maxWidth: .infinity)
        .background {
            ReaderGlass(shape: UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28), tint: 0.55)
                .ignoresSafeArea(edges: .bottom)
        }
        .offset(y: max(drag, 0))
        .gesture(
            DragGesture(minimumDistance: 12)
                .onChanged { drag = $0.translation.height }
                .onEnded { value in
                    if value.translation.height > 80 || value.predictedEndTranslation.height > 200 {
                        onClose()
                    }
                    withAnimation(.spring(duration: 0.25)) { drag = 0 }
                }
        )
        .foregroundStyle(.white)
        .tint(Color.novelsAccent)
        .environment(\.colorScheme, .dark)
        // A panel over the page: it grows with the text size up to a point, then scrolls.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Quick settings")
    }

    private var content: some View {
        VStack(spacing: 14) {
            Capsule().fill(.white.opacity(0.35)).frame(width: 36, height: 5)
                .accessibilityHidden(true)
            Picker("Tab", selection: $tab) {
                ForEach(NovelQuickTab.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            switch tab {
            case .reading: reading
            case .text: text
            case .colours: colours
            }
            Toggle("Keep screen on", isOn: $model.settings.keepAwake)
                .frame(minHeight: 44)
            Button(action: onAll) {
                HStack(spacing: 8) {
                    Text("All reader settings")
                    Image(systemName: "chevron.right").font(.caption.weight(.bold))
                }
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: Reading

    private var reading: some View {
        VStack(spacing: 14) {
            section("Mode") {
                HStack(spacing: 8) {
                    ForEach(NovelReadingMode.allCases) { mode in
                        NovelQuickChip(title: String(localized: mode.title), isOn: model.readingMode == mode) {
                            model.readingMode = mode
                        }
                    }
                }
                Text(model.readingMode.explanation)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.72))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            section("Text size") { sizeRow }
            section("Theme") { swatches }
            if model.autoScrollAvailable {
                section("Auto-scroll") { autoScroll }
            }
        }
    }

    private var sizeRow: some View {
        HStack(spacing: 12) {
            sizeButton("A", serifSize: 14, label: "Smaller text", delta: -1)
            Slider(
                value: Binding(
                    get: { Double(model.settings.fontSize) },
                    set: { model.settings.fontSize = Int($0.rounded()) }
                ),
                in: 12 ... 40,
                step: 1
            )
            .accessibilityLabel("Text size")
            .accessibilityValue("\(model.settings.fontSize) points")
            sizeButton("A", serifSize: 21, label: "Larger text", delta: 1)
        }
    }

    private func sizeButton(_ title: String, serifSize: CGFloat, label: LocalizedStringKey, delta: Int) -> some View {
        Button {
            model.settings.fontSize = min(40, max(12, model.settings.fontSize + delta))
        } label: {
            Text(title)
                .font(.system(size: serifSize, weight: .semibold, design: .serif))
                .frame(width: 44, height: 44)
                .background(.white.opacity(0.14), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var swatches: some View {
        HStack {
            ForEach(NovelReaderSettings.themes, id: \.self) { theme in
                if theme != NovelReaderSettings.themes.first {
                    Spacer(minLength: 0)
                }
                swatch(theme)
            }
        }
    }

    private func swatch(_ theme: String) -> some View {
        let selected = model.settings.theme == theme
        let base = NovelReaderSettings.baseColours[theme]
        let background = theme == "custom" ? model.settings.customBg : base?.bg ?? "#FFFFFF"
        let foreground = theme == "custom" ? model.settings.customFg : base?.fg ?? "#000000"
        return Button {
            model.settings.theme = theme
            model.settings.followSystem = false
        } label: {
            ZStack {
                if theme == "custom", !selected {
                    Circle().fill(.white.opacity(0.14))
                    Image(systemName: "plus").font(.system(size: 17, weight: .bold))
                } else {
                    Circle().fill(Color(hexString: background))
                    Text("Aa")
                        .font(.system(size: 17, weight: .semibold, design: .serif))
                        .foregroundStyle(Color(hexString: foreground))
                }
            }
            .frame(width: 50, height: 50)
            .overlay {
                Circle().strokeBorder(selected ? Color.novelsAccent : .white.opacity(0.18), lineWidth: 2)
            }
            .overlay {
                if selected {
                    Circle().strokeBorder(Color.black.opacity(0.6), lineWidth: 2).padding(2)
                }
            }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(theme == "custom" ? "Custom colours" : theme.capitalized)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var speedLabel: String {
        NovelAutoScroll.label(step: NovelAutoScroll.startStep(saved: model.settings.autoScroll))
    }

    private var autoScroll: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                Button {
                    model.toggleAuto()
                } label: {
                    Image(systemName: model.autoRunning ? "pause.fill" : "play.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(model.autoRunning ? Color.novelsOnAccent : .white)
                        .frame(width: 44, height: 44)
                        .background(model.autoRunning ? Color.novelsAccent : .white.opacity(0.14), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(model.autoRunning ? "Pause auto-scroll" : "Start auto-scroll")
                Slider(
                    value: Binding(
                        get: { Double(NovelAutoScroll.startStep(saved: model.settings.autoScroll)) },
                        set: { model.setAutoSpeed(Int($0.rounded())) }
                    ),
                    in: Double(NovelAutoScroll.steps.lowerBound) ... Double(NovelAutoScroll.steps.upperBound),
                    step: 1
                )
                .accessibilityLabel("Auto-scroll speed")
                .accessibilityValue(NovelAutoScroll.label(step: model.settings.autoScroll))
            }
            Text("\(speedLabel). It pauses while you touch the page and stops at the end of the book.")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.72))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Text

    private var text: some View {
        VStack(spacing: 14) {
            section("Font") {
                HStack(spacing: 8) {
                    ForEach(["newsreader", "atkinson", "system-serif", "system-sans"], id: \.self) { font in
                        NovelQuickChip(title: Self.fontName(font), isOn: model.settings.font == font) {
                            model.settings.font = font
                        }
                    }
                }
            }
            section("Text size") { sizeRow }
            section("Line spacing") {
                valueSlider(
                    value: $model.settings.lineSpacing, range: 1 ... 2.5, step: 0.05,
                    label: "Line spacing", shown: String(format: "%.2f", model.settings.lineSpacing)
                )
            }
            section("Margins") {
                valueSlider(
                    value: Binding(
                        get: { Double(model.settings.marginH) },
                        set: { model.settings.marginH = Int($0.rounded()) }
                    ),
                    range: 0 ... 96, step: 4, label: "Margins", shown: "\(model.settings.marginH)"
                )
            }
            Toggle("Justify text", isOn: Binding(
                get: { model.settings.align == "justify" },
                set: { model.settings.align = $0 ? "justify" : "start" }
            ))
            .frame(minHeight: 44)
        }
    }

    private static func fontName(_ font: String) -> String {
        switch font {
        case "newsreader": "Newsreader"
        case "atkinson": "Atkinson"
        case "system-serif": String(localized: "Serif")
        default: String(localized: "Sans")
        }
    }

    private func valueSlider(
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double,
        label: LocalizedStringKey,
        shown: String
    ) -> some View {
        HStack(spacing: 12) {
            Slider(value: value, in: range, step: step)
                .accessibilityLabel(label)
                .accessibilityValue(shown)
            Text(shown)
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.white.opacity(0.72))
                .frame(minWidth: 44, alignment: .trailing)
        }
    }

    // MARK: Colours

    private var colours: some View {
        VStack(spacing: 14) {
            section("Theme") { swatches }
            section("Dim") {
                valueSlider(
                    value: Binding(
                        get: { Double(model.settings.dim) },
                        set: { model.settings.dim = Int($0.rounded()) }
                    ),
                    range: 0 ... 60, step: 5, label: "Dim", shown: "\(model.settings.dim)%"
                )
            }
            Toggle("Follow the system appearance", isOn: $model.settings.followSystem)
                .frame(minHeight: 44)
        }
    }

    private func section(_ title: LocalizedStringKey, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption2.weight(.bold))
                .tracking(0.8)
                .textCase(.uppercase)
                .foregroundStyle(.white.opacity(0.72))
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }
}

/// A rounded choice of the quick settings: the accent when chosen.
struct NovelQuickChip: View {
    let title: String
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .foregroundStyle(isOn ? Color.novelsOnAccent : .white)
                .background(isOn ? Color.novelsAccent : .white.opacity(0.14), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
