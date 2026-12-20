import SwiftUI

/// What tapping a catalog title does, "Add to Plan to watch", and the info page.
struct CatalogActions {
    var open: @MainActor (CatalogMedia) -> Void
    var addToPlan: @MainActor (CatalogMedia) -> Void
    var info: @MainActor (CatalogMedia) -> Void

    static let none = CatalogActions(open: { _ in }, addToPlan: { _ in }, info: { _ in })
}

extension EnvironmentValues {
    @Entry var catalogActions: CatalogActions = .none
}

extension View {
    /// Gives the page's catalog titles their actions: a tap opens the AniList-backed title page exactly as Search
    /// does (`AniListTitle.route`), which finds the title on the installed sources itself.
    func catalogOpener() -> some View {
        modifier(CatalogOpenerModifier())
    }
}

private struct CatalogOpenerModifier: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(\.navigate) private var navigate

    func body(content: Content) -> some View {
        content
            .environment(\.catalogActions, CatalogActions(
                open: { navigate(AniListTitle.route($0, english: TitleAliases.shared.englishOn)) },
                addToPlan: { media in Task { await CatalogOpenerAddToPlan.run(media, app: app) } },
                info: { navigate(.catalogInfo($0)) }
            ))
    }
}
