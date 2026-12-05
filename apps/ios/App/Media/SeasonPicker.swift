import SwiftUI

/// How a series page shows its seasons (`media.seasons.style`): poster cards like Nuvio, or plain text tabs.
enum SeasonPickerStyle: String {
    case cards, tabs

    static let key = "media.seasons.style"
}

/// A series' seasons on its Episodes tab: a row of season cards (the season's poster, else the show's, its name and
/// episode count; the picked one outlined), or text tabs "Season 1 · Season 2 …". Specials come last. The small
/// button switches between the two and the choice is remembered.
struct SeasonPicker: View {
    @Bindable var model: MediaDetailModel

    @AppStorage(SeasonPickerStyle.key) private var style: SeasonPickerStyle = .cards
    @Environment(\.palette) private var palette

    private var selected: Double? {
        model.season ?? model.seasons.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Seasons").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Button {
                    Haptics.play(.toggle)
                    Motion.animate(.snappy(duration: 0.25)) { style = style == .cards ? .tabs : .cards }
                } label: {
                    Image(systemName: style == .cards ? "textformat" : "rectangle.grid.1x2")
                        .font(.system(size: 15, weight: .medium))
                        .frame(width: 36, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel(style == .cards ? "Show seasons as text" : "Show seasons as cards")
                .accessibilityIdentifier("media.seasons.style")
            }
            .padding(.leading, 20)
            .padding(.trailing, 12)
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: style == .cards ? 12 : 8) {
                        ForEach(model.seasons, id: \.self) { season in
                            Button {
                                Haptics.play(.selection)
                                Motion.animate(.snappy(duration: 0.25)) { model.season = season }
                            } label: {
                                if style == .cards {
                                    card(season)
                                } else {
                                    tab(season)
                                }
                            }
                            .buttonStyle(.plain)
                            .id(season)
                            .accessibilityAddTraits(season == selected ? .isSelected : [])
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .onAppear {
                    model.season = model.season ?? model.seasons.first
                    if let selected {
                        proxy.scrollTo(selected, anchor: .center)
                    }
                }
            }
        }
        .padding(.top, 14)
        .accessibilityIdentifier("media.seasons")
    }

    private func card(_ season: Double) -> some View {
        let isSelected = season == selected
        let count = model.seasonEpisodeCounts[season] ?? 0
        return VStack(alignment: .leading, spacing: 4) {
            MediaPoster(title: model.seasonName(season), coverURL: model.seasonPoster(season))
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(isSelected ? palette.primary : .clear, lineWidth: 3)
                }
                .opacity(isSelected ? 1 : 0.75)
            Text(model.seasonName(season))
                .font(.subheadline.weight(isSelected ? .bold : .semibold))
                .foregroundStyle(isSelected ? palette.primary : Color.primary)
                .lineLimit(1)
            Text("\(count) episode\(count == 1 ? "" : "s")")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(width: 96)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func tab(_ season: Double) -> some View {
        let isSelected = season == selected
        return Text(MediaDetailModel.seasonTitle(season))
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(isSelected ? palette.onPrimary : Color.primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background {
                if isSelected {
                    Capsule().fill(palette.primary)
                } else {
                    Capsule().fill(.primary.opacity(0.07))
                }
            }
    }
}
