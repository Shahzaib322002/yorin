import MangaData
import SwiftUI

/// Switches for the optional rows on a series page.
enum DetailsExtras {
    static let moreLikeThisKey = "details.showMoreLikeThis"
    /// Whether "More like this" is expanded; one choice for every series.
    static let moreLikeThisExpandedKey = "details.moreLikeThisExpanded"
    static let personalKey = "details.showPersonalRows"
}

// MARK: Extras

extension MangaDetailsView {
    /// "More like this", under the series header and above the chapters. Can be turned off
    /// in Settings › Library.
    @ViewBuilder
    func moreLikeThisSection(_ manga: MangaRecord) -> some View {
        if showMoreLikeThis {
            MoreLikeThisSection(manga: manga, model: recommendations)
        }
    }

    /// Your score and notes, under the chapters so the top stays the series and its chapters.
    /// Can be turned off in Settings › Library.
    @ViewBuilder
    func extrasSection(_ manga: MangaRecord) -> some View {
        if showPersonalRows {
            Section {
                PersonalDetailsRows(manga: manga, chapters: model.chapters)
            }
        }
    }
}
