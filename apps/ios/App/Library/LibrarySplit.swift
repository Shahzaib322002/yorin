import SwiftUI

/// iPad in a wide window: the library in a middle column and the series picked in it beside
/// it (the sidebar shell's three-column layout). Everything else navigates as before: deep
/// links, Handoff and Spotlight push onto the library's stack, which is the details column,
/// and the reader still takes the whole window.
enum LibrarySplit {
    /// Window width from which the library and details sit side by side.
    static let minimumWidth: CGFloat = 1000
    /// Window width from which the sidebar stays visible beside both.
    static let allColumnsWidth: CGFloat = 1300

    static func applies(to item: SidebarItem, width: CGFloat) -> Bool {
        guard width >= minimumWidth else { return false }
        switch item {
        case .tab(.library), .category: return true
        default: return false
        }
    }

    /// The details column before a series is picked.
    struct Placeholder: View {
        var body: some View {
            ContentUnavailableView(
                "No series selected",
                systemImage: "books.vertical",
                description: Text("Pick a series in your library to see it here.")
            )
            .themedBackground()
        }
    }
}

/// Opens a library series in the details column instead of pushing it, when the library sits
/// beside one.
struct LibraryOpener: Sendable {
    /// The series shown in the details column.
    var selected: Int64?
    let open: @MainActor @Sendable (Int64) -> Void
}

extension EnvironmentValues {
    @Entry var libraryOpener: LibraryOpener?
}
