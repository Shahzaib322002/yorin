import NovelCore
import SwiftUI

/// The "Details" block under the head of a title page: rating stars and rows from the catalog, then where they come
/// from. States: loading skeleton, no match / unlinked ("Find details"), offline or error (a quiet line and Retry).
struct NovelDetailsBlock: View {
    let model: NovelCatalogDetailsModel
    let onFind: () -> Void
    let onRetry: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch model.phase {
            case .loading:
                skeleton
            case let .linked(details, manual):
                linked(details, manual: manual)
            case .none:
                empty("No details from catalogs yet.")
            case .unlinked:
                empty("Details are unlinked.")
            case .error:
                HStack(spacing: 8) {
                    Label("Details couldn't be loaded.", systemImage: "wifi.slash")
                        .font(.footnote)
                        .foregroundStyle(Color.novelsMuted)
                    Spacer(minLength: 0)
                    Button("Retry", action: onRetry)
                        .font(.footnote.weight(.semibold))
                        .frame(minHeight: 44)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("novel-details-block")
    }

    private var skeleton: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Details").font(.headline)
            ForEach(0 ..< 3, id: \.self) { _ in
                Text("Label placeholder value").font(.subheadline).redacted(reason: .placeholder)
            }
        }
        .accessibilityLabel("Loading details")
    }

    private func empty(_ text: String) -> some View {
        HStack(spacing: 8) {
            Text(text).font(.footnote).foregroundStyle(Color.novelsMuted)
            Spacer(minLength: 0)
            Button("Find details", action: onFind)
                .font(.footnote.weight(.semibold))
                .frame(minHeight: 44)
        }
    }

    @ViewBuilder
    private func linked(_ details: NovelCatalogDetails, manual: Bool) -> some View {
        let merged = NovelDetailsPage.merge(
            NovelDetailsPage.EntryFields(description: nil, genres: [], coverUrl: nil),
            details
        )
        if !merged.rows.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Details").font(.headline).accessibilityAddTraits(.isHeader)
                    if let stars = merged.stars {
                        starRow(stars)
                    }
                }
                ForEach(merged.rows, id: \.label) { row in
                    let layout = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                        : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
                    layout {
                        Text(row.label)
                            .font(.subheadline)
                            .foregroundStyle(Color.novelsMuted)
                            .frame(minWidth: 110, alignment: .leading)
                        Text(row.value)
                            .font(.subheadline)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        sourceLine(details, merged: merged, manual: manual)
    }

    private func starRow(_ stars: NovelDetailsPage.Stars) -> some View {
        HStack(spacing: 2) {
            ForEach(0 ..< 5, id: \.self) { index in
                Image(systemName: index < stars.full ? "star.fill"
                    : (index == stars.full && stars.half ? "star.leadinghalf.filled" : "star"))
                    .foregroundStyle(Color.novelsAccent)
                    .imageScale(.small)
            }
        }
        .accessibilityHidden(true)
    }

    private func sourceLine(
        _ details: NovelCatalogDetails,
        merged: NovelDetailsPage.Merged,
        manual: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let url = merged.sourceUrl.flatMap(URL.init(string:)), let source = merged.source {
                Link(destination: url) {
                    Label(source, systemImage: "arrow.up.right.square")
                        .font(.footnote.weight(.semibold))
                        .frame(minHeight: 44, alignment: .leading)
                }
            } else if let source = merged.source {
                Text(source).font(.footnote.weight(.semibold))
            }
            Text(manual ? "Your match: \(details.title)" : "Matched automatically: \(details.title)")
                .font(.footnote)
                .foregroundStyle(Color.novelsMuted)
        }
    }
}
