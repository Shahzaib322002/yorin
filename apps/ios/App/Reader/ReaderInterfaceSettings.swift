import MangaCore
import SwiftUI

/// The tabs of the reader's settings sheet.
enum ReaderSettingsTab: String, CaseIterable, Identifiable {
    case reading = "Reading"
    case interface = "Interface"

    var id: String {
        rawValue
    }
}

/// The reader settings sheet's Interface tab: the overlay style, what is shown on screen,
/// how the controls behave and the shortcuts button's gestures.
struct ReaderInterfaceSettingsSections: View {
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.palette) private var palette

    var body: some View {
        @Bindable var preferences = preferences
        @Bindable var settings = ReaderSettings.shared
        Section {
            HStack(spacing: 10) {
                ForEach(ReaderOverlayStyle.allCases, id: \.self) { style in
                    StyleCard(style: style, selected: settings.overlayStyle == style) {
                        settings.overlayStyle = style
                    }
                }
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
            .listRowBackground(Color.clear)
        } header: {
            Text("Style")
        }
        Section {
            Toggle("Page slider", isOn: $settings.showPageSlider)
            Toggle("Previous / next chapter buttons", isOn: $settings.showChapterButtons)
            Toggle("Page number while reading", isOn: $preferences.showPageNumber)
        } header: {
            Text("Show on screen")
        } footer: {
            Text("The page number is a small pill at the bottom while the controls are hidden.")
        }
        .themedRows()
        Section {
            Picker("Slider position", selection: $settings.minimalSliderSide) {
                Text("Left").tag(ReaderMinimalSliderSide.left)
                Text("Right").tag(ReaderMinimalSliderSide.right)
                Text("Bottom").tag(ReaderMinimalSliderSide.bottom)
            }
            Picker("Buttons position", selection: $settings.minimalButtonsSide) {
                Text("Left").tag(ReaderMinimalButtonsSide.left)
                Text("Right").tag(ReaderMinimalButtonsSide.right)
            }
            if settings.minimalSliderSide != .bottom {
                Picker("Slider height", selection: $settings.minimalSliderPlacement) {
                    Text("Low").tag(ReaderMinimalSliderPlacement.low)
                    Text("Lower middle").tag(ReaderMinimalSliderPlacement.lowerMiddle)
                    Text("Middle").tag(ReaderMinimalSliderPlacement.middle)
                    Text("High").tag(ReaderMinimalSliderPlacement.high)
                }
            }
            NavigationLink {
                MinimalButtonsPicker()
            } label: {
                LabeledContent(
                    "Buttons",
                    value: settings.minimalButtons.isEmpty
                        ? "None"
                        : "\(settings.minimalButtons.count) of \(ReaderMinimalButton.maxCount)"
                )
            }
        } header: {
            Text("Minimal style")
        } footer: {
            Text("Buttons sit under the settings gear.")
        }
        .themedRows()
        Section("Behaviour") {
            Toggle("Hide controls when scrolling", isOn: $settings.hideControlsWhenScrolling)
        }
        .themedRows()
        Section {
            LabeledContent("Tap", value: "Show shortcuts")
            shortcutPicker("Long press", .longPress)
            shortcutPicker("Double tap", .doubleTap)
            shortcutPicker("Swipe right", .swipeRight)
            shortcutPicker("Swipe left", .swipeLeft)
        } header: {
            Text("Shortcuts button (Minimal)")
        }
        .themedRows()
    }

    private func shortcutPicker(_ title: String, _ gesture: ReaderShortcutGesture) -> some View {
        let settings = ReaderSettings.shared
        return Picker(title, selection: Binding(
            get: { settings.shortcuts[gesture] },
            set: { settings.shortcuts[gesture] = $0 }
        )) {
            ForEach(ReaderShortcutAction.pickerOrder, id: \.self) { Text($0.title).tag($0) }
        }
    }
}

/// Chooses the buttons under Minimal's gear: up to three, ordered with the arrows.
private struct MinimalButtonsPicker: View {
    @Environment(\.palette) private var palette

    var body: some View {
        let settings = ReaderSettings.shared
        let chosen = settings.minimalButtons
        let full = chosen.count >= ReaderMinimalButton.maxCount
        List {
            Section {
                ForEach(Array(chosen.enumerated()), id: \.element) { index, button in
                    chosenRow(button, index: index, count: chosen.count)
                }
                .onDelete { offsets in
                    var list = settings.minimalButtons
                    list.remove(atOffsets: offsets)
                    settings.minimalButtons = list
                }
                if chosen.isEmpty {
                    Text("No buttons").foregroundStyle(.secondary)
                }
            } header: {
                Text("Shown, in order")
            } footer: {
                if full {
                    Text("Up to \(ReaderMinimalButton.maxCount) buttons. Remove one to add another.")
                } else {
                    Text("Use the arrows to reorder, or remove a button to add another.")
                }
            }
            .themedRows()
            Section("Available") {
                ForEach(ReaderMinimalButton.allCases.filter { !chosen.contains($0) }, id: \.self) { button in
                    row(button, chosen: false).disabled(full)
                }
            }
            .themedRows()
        }
        .navigationTitle("Buttons")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// A chosen button: move up, move down and remove, as plain buttons (edit-mode handles don't show in this sheet).
    private func chosenRow(_ button: ReaderMinimalButton, index: Int, count: Int) -> some View {
        HStack(spacing: 14) {
            Label(button.title, systemImage: button.systemImage)
                .foregroundStyle(palette.primary)
            Spacer()
            Button { move(index, by: -1) } label: { Image(systemName: "chevron.up") }
                .disabled(index == 0)
                .accessibilityLabel("Move up")
            Button { move(index, by: 1) } label: { Image(systemName: "chevron.down") }
                .disabled(index == count - 1)
                .accessibilityLabel("Move down")
            Button {
                ReaderSettings.shared.minimalButtons.remove(at: index)
            } label: {
                Image(systemName: "minus.circle.fill").foregroundStyle(.red)
            }
            .accessibilityLabel("Remove")
        }
        .buttonStyle(.borderless)
    }

    private func move(_ index: Int, by offset: Int) {
        var list = ReaderSettings.shared.minimalButtons
        let target = index + offset
        guard list.indices.contains(index), list.indices.contains(target) else { return }
        list.swapAt(index, target)
        ReaderSettings.shared.minimalButtons = list
    }

    private func row(_ button: ReaderMinimalButton, chosen: Bool) -> some View {
        Button {
            guard !chosen else { return }
            let settings = ReaderSettings.shared
            if settings.minimalButtons.count < ReaderMinimalButton.maxCount {
                settings.minimalButtons.append(button)
            }
        } label: {
            Label(button.title, systemImage: button.systemImage)
                .foregroundStyle(chosen ? palette.primary : .primary)
        }
        .buttonStyle(.plain)
        .accessibilityHint(chosen ? "" : "Adds this button")
    }
}

extension ReaderMinimalButton {
    var title: String {
        switch self {
        case .rotationLock: "Rotation lock"
        case .bookmarkChapter: "Bookmark chapter"
        default: shortcutAction?.title ?? rawValue
        }
    }

    var systemImage: String {
        switch self {
        case .rotationLock: "lock.rotation"
        case .bookmarkChapter: "bookmark"
        default: shortcutAction?.systemImage ?? "circle"
        }
    }
}

/// A style choice: a tiny preview of the overlay and its name.
private struct StyleCard: View {
    let style: ReaderOverlayStyle
    let selected: Bool
    let choose: () -> Void

    @Environment(\.palette) private var palette

    var body: some View {
        Button(action: choose) {
            VStack(alignment: .leading, spacing: 8) {
                preview
                    .frame(height: 130)
                    .background(Color(red: 0.165, green: 0.188, blue: 0.314), in: RoundedRectangle(cornerRadius: 8))
                Text(style == .regular ? "Regular" : "Minimal").font(.subheadline.weight(.semibold))
                Text(style == .regular ? "All controls on screen" : "Small glass controls at the edges")
                    .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
            }
            .foregroundStyle(.primary)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(selected ? palette.primary : .clear, lineWidth: 2)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(style == .regular ? "Regular" : "Minimal")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private var piece: Color {
        .black.opacity(0.62)
    }

    /// The same page content behind both previews.
    private var page: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 3).fill(.white.opacity(0.22)).frame(width: 70, height: 28)
                .rotationEffect(.degrees(-4)).offset(x: -4, y: -30)
            RoundedRectangle(cornerRadius: 3).fill(.white.opacity(0.22)).frame(width: 64, height: 32)
                .rotationEffect(.degrees(3)).offset(x: 8, y: 6)
            RoundedRectangle(cornerRadius: 3).fill(.white.opacity(0.22)).frame(width: 70, height: 26)
                .rotationEffect(.degrees(-2)).offset(x: 2, y: 40)
        }
    }

    private func dot(_ size: CGFloat) -> some View {
        Circle().fill(.white.opacity(0.7)).frame(width: size, height: size)
    }

    private var preview: some View {
        ZStack {
            page
            switch style {
            case .regular:
                // The real Regular overlay: a bar across the top (close, title, actions) and the
                // whole bottom: slider between the chapter buttons, then mode, play, quick, settings.
                VStack(spacing: 0) {
                    HStack(spacing: 4) {
                        dot(10)
                        VStack(alignment: .leading, spacing: 2) {
                            Capsule().fill(.white.opacity(0.8)).frame(width: 34, height: 3)
                            Capsule().fill(.white.opacity(0.45)).frame(width: 22, height: 2)
                        }
                        Spacer(minLength: 0)
                        dot(8); dot(8); dot(8); dot(8)
                    }
                    .padding(5)
                    .frame(height: 22)
                    .background(piece, in: RoundedRectangle(cornerRadius: 7))
                    Spacer(minLength: 0)
                    VStack(spacing: 5) {
                        HStack(spacing: 4) {
                            dot(9)
                            Capsule().fill(.white.opacity(0.35)).frame(height: 3)
                                .overlay(alignment: .leading) {
                                    Capsule().fill(.white.opacity(0.85)).frame(width: 26, height: 3)
                                }
                            dot(9)
                        }
                        HStack(spacing: 4) {
                            Capsule().fill(.white.opacity(0.7)).frame(width: 30, height: 9)
                            Spacer(minLength: 0)
                            dot(9); dot(9); dot(9)
                        }
                    }
                    .padding(6)
                    .frame(height: 44)
                    .background(piece, in: RoundedRectangle(cornerRadius: 8))
                }
                .padding(5)
            case .minimal:
                VStack(spacing: 0) {
                    HStack(spacing: 4) {
                        dot(12).padding(0).background(piece, in: Circle())
                        HStack {
                            Capsule().fill(.white.opacity(0.8)).frame(width: 36, height: 3)
                            Spacer(minLength: 0)
                            dot(7)
                        }
                        .padding(.horizontal, 6)
                        .frame(height: 12)
                        .background(piece, in: Capsule())
                    }
                    HStack {
                        Spacer()
                        VStack(spacing: 4) {
                            dot(12).background(piece, in: Circle())
                            dot(12).background(piece, in: Circle())
                        }
                    }
                    .padding(.top, 4)
                    Spacer(minLength: 0)
                }
                .padding(5)
                VStack(spacing: 4) {
                    Spacer(minLength: 0)
                    Circle().stroke(.white.opacity(0.8), style: StrokeStyle(lineWidth: 1, dash: [2, 1.5]))
                        .frame(width: 12, height: 12).background(piece, in: Circle())
                    Capsule().fill(piece).frame(width: 12, height: 32)
                        .overlay(alignment: .top) {
                            Capsule().fill(.white.opacity(0.85)).frame(width: 12, height: 8)
                        }
                    Capsule().fill(piece).frame(width: 12, height: 20)
                }
                .padding(5)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            }
        }
    }
}
