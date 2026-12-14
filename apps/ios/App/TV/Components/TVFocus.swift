import Observation
import SwiftUI

/// What can hold focus in the shell: a rail item or one piece of content (a card, a button, a chip).
enum TVFocusID: Hashable {
    case rail(TVSection)
    case item(String)
}

extension EnvironmentValues {
    /// Where rows start from the left edge: right of the collapsed rail on the sections, the safe margin on a title
    /// page (which has no rail).
    @Entry var tvInset: CGFloat = TVTheme.contentInset

    /// The page's focus state, shared by its cards so rows can restore and the cards can show their title.
    @Entry var tvFocus: FocusState<TVFocusID?>.Binding? = nil

    /// The page's focus memory (the first focusable thing on arrival).
    @Entry var tvMemory: TVFocusMemory? = nil

    /// Opens a title's page.
    @Entry var tvOpen: @MainActor (TVItem) -> Void = { _ in }

    /// Plays (or resumes) a title.
    @Entry var tvPlay: @MainActor (TVItem) -> Void = { _ in }

    /// A row tells the page which of its cards was focused last (`row key`, `item id`).
    @Entry var tvReportFocus: @MainActor (String, String) -> Void = { _, _ in }

    /// The last focused card of a row, for restoring focus when the row is entered again.
    @Entry var tvRestore: @MainActor (String) -> String? = { _ in nil }
}

/// Remembers the last focused card of each row for one page.
@MainActor
@Observable
final class TVFocusMemory {
    @ObservationIgnored private var rows: [String: String] = [:]
    var lastItem: String?
    /// The first focusable thing that appeared on the page: where focus goes on arrival.
    private(set) var firstItem: String?

    /// A page names the row focus should start on (appearance order is not reliable for a page of plain rows).
    func prefer(_ id: String) {
        firstItem = id
    }

    func registerFirst(_ id: String) {
        if firstItem == nil || (id == "hero.play" && firstItem?.hasPrefix("hero.") == false) {
            firstItem = id
        }
    }

    func report(row: String, item: String) {
        rows[row] = item
        lastItem = item
    }

    func item(in row: String) -> String? {
        rows[row]
    }
}

extension View {
    /// Registers this view for focus under `id` (a card or button) on the page's shared focus state.
    func tvFocusable(_ id: String, first: Bool = false) -> some View {
        modifier(TVFocusableModifier(id: id, first: first))
    }
}

private struct TVFocusableModifier: ViewModifier {
    let id: String
    var first = false
    @Environment(\.tvFocus) private var focus
    @Environment(\.tvMemory) private var memory
    @FocusState private var local: TVFocusID?

    func body(content: Content) -> some View {
        content
            .focused(focus ?? $local, equals: .item(id))
            .onAppear {
                if first {
                    memory?.prefer(id)
                } else {
                    memory?.registerFirst(id)
                }
            }
    }
}

/// True while the card or button registered under `id` has focus.
struct TVFocusReader<Content: View>: View {
    let id: String
    @ViewBuilder var content: (Bool) -> Content
    @Environment(\.tvFocus) private var focus

    var body: some View {
        content(focus?.wrappedValue == .item(id))
    }
}
