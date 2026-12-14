import SwiftUI

/// What the Sources page asks setup sync (`docs/setup-sync.md`) for. Setup sync fills it by putting a value in the
/// environment (`.environment(\.sourcesAccountSetup, …)`) near the app root. Without one, or when `summary` answers
/// nil (signed out, or nothing in the account), the "From your account" row is not shown.
struct SourcesAccountSetup {
    /// The row's second line and whether something needs the user.
    struct Summary: Equatable {
        /// "14 of 17 set up · 2 need you".
        var subtitle: String
        /// What the first-run card says: "17 sources in your Yorin account".
        var count: Int
        var needsYou: Bool
    }

    var summary: @MainActor () -> Summary?
    /// Opens the "Set up from your account" sheet.
    var open: @MainActor () -> Void
}

extension EnvironmentValues {
    @Entry var sourcesAccountSetup: SourcesAccountSetup?
}

/// The page's top row: "From your account".
struct SourcesAccountRow: View {
    let summary: SourcesAccountSetup.Summary
    let open: () -> Void

    @Environment(\.palette) private var palette

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(palette.readableAccent(on: palette.background))
                    .frame(width: 34, height: 34)
                    .background(palette.primary.opacity(0.16), in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text("From your account").font(.subheadline.weight(.semibold))
                    Text(summary.subtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sourcesCard()
        .accessibilityIdentifier("sources-account-row")
    }
}
