import SwiftUI

/// A setting a release offers to switch on or off from the "What's new" sheet. Each is bound to
/// the same storage as its row in Settings, so the two always agree.
enum FeatureSwitch: String, Identifiable, Equatable {
    case seriesScoreAndNotes
    case moreLikeThis
    case dailyGoal
    case readerNote
    case englishTitles
    case media
    case novels

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .seriesScoreAndNotes: "Score & notes on series pages"
        case .moreLikeThis: "More like this on series pages"
        case .dailyGoal: "Daily chapter goal"
        case .readerNote: "Chapters-today note in the reader"
        case .englishTitles: "English titles"
        case .media: "Anime, Movies & TV"
        case .novels: "Books"
        }
    }

    var systemImage: String {
        switch self {
        case .seriesScoreAndNotes: "star.fill"
        case .moreLikeThis: "square.stack.3d.up.fill"
        case .dailyGoal: "target"
        case .readerNote: "text.bubble.fill"
        case .englishTitles: "character.bubble.fill"
        case .media: "play.rectangle.fill"
        case .novels: "book.closed.fill"
        }
    }

    var color: Color {
        switch self {
        case .seriesScoreAndNotes: .yellow
        case .moreLikeThis: .purple
        case .dailyGoal: .green
        case .readerNote: .blue
        case .englishTitles: .indigo
        case .media: .pink
        case .novels: .novelsAccent
        }
    }
}

/// A toggle row for one `FeatureSwitch`.
struct FeatureSwitchRow: View {
    let feature: FeatureSwitch

    @AppStorage(DetailsExtras.personalKey) private var showPersonalRows = false
    @AppStorage(DetailsExtras.moreLikeThisKey) private var showMoreLikeThis = true
    @Bindable private var titles = TitleAliases.shared
    @Bindable private var habits = HabitSettings.shared
    @Bindable private var modes = MediaModeStore.shared

    var body: some View {
        Toggle(isOn: binding) {
            // The same label as every other Settings row, so the icon sits in line with theirs.
            SettingsLabel(feature.title, systemImage: feature.systemImage, color: feature.color)
        }
        .disabled(isLastMode)
    }

    /// The last mode that is on stays on.
    private var isLastMode: Bool {
        switch feature {
        case .media: modes.modeFlags.isMediaOn && modes.modeFlags.settingMedia(on: false) == nil
        case .novels: modes.modeFlags.isOn(.novels) && !modes.modeFlags.canTurnOff(.novels)
        default: false
        }
    }

    private var binding: Binding<Bool> {
        switch feature {
        case .seriesScoreAndNotes: $showPersonalRows
        case .moreLikeThis: $showMoreLikeThis
        case .dailyGoal: $habits.goalEnabled
        case .readerNote: $habits.readerToast
        case .englishTitles: $titles.englishOn
        case .media: Binding { modes.modeFlags.isMediaOn } set: { modes.setMediaOn($0) }
        case .novels: Binding { modes.modeFlags.isOn(.novels) } set: { modes.setOn(.novels, $0) }
        }
    }
}
