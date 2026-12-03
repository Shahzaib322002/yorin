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
    /// Gives the page's catalog titles their actions: open on the matched source (finding the match first behind a
    /// short "Finding it on your sources…" card) or the AniList info page when no source has it.
    func catalogOpener() -> some View {
        modifier(CatalogOpenerModifier())
    }
}

private struct CatalogOpenerModifier: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(\.navigate) private var navigate
    @State private var pending: CatalogMedia?
    @State private var task: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .environment(\.catalogActions, CatalogActions(
                open: open,
                addToPlan: { media in Task { await CatalogOpenerAddToPlan.run(media, app: app) } },
                info: { navigate(.catalogInfo($0)) }
            ))
            .overlay {
                if let pending {
                    FindingCard(title: pending.title) { cancel() }
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                }
            }
            .animation(.snappy(duration: 0.2), value: pending)
            .onDisappear { cancel() }
    }

    private func open(_ media: CatalogMedia) {
        guard pending == nil else { return }
        pending = media
        task = Task {
            let match = await CatalogMatcher(app: app).match(media)
            guard !Task.isCancelled, pending == media else { return }
            pending = nil
            if let match {
                navigate(.mediaDetail(match.target))
            } else {
                navigate(.catalogInfo(media))
            }
        }
    }

    private func cancel() {
        task?.cancel()
        task = nil
        pending = nil
    }
}

/// The small card over the page while the matcher looks for a title.
private struct FindingCard: View {
    let title: String
    let cancel: () -> Void

    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            Color.black.opacity(0.25).ignoresSafeArea()
                .onTapGesture(perform: cancel)
            VStack(alignment: .leading, spacing: 14) {
                Text(title).font(.headline).lineLimit(2)
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Finding it on your sources…").font(.subheadline).foregroundStyle(.secondary)
                }
                HStack {
                    Spacer()
                    Button("Cancel", action: cancel)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(palette.primary)
                }
            }
            .padding(20)
            .frame(maxWidth: 320)
            .background(
                palette.card(dark: colorScheme == .dark),
                in: RoundedRectangle(cornerRadius: 20, style: .continuous)
            )
            .shadow(color: .black.opacity(0.18), radius: 24, y: 10)
            .padding(32)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
        }
    }
}
