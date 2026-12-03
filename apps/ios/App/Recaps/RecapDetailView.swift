import MangaData
import SwiftUI

/// One period's full recap: the headline card, top series with covers, reading by day and
/// time of day, genres, new and finished series, and the comparison with the period before.
/// Shared as an image from the toolbar.
struct RecapDetailView: View {
    let period: RecapPeriod
    /// Already loaded by the recaps list; loaded here when opened from Recents.
    var library: RecapLibrary?

    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @State private var recap: Recap?
    @State private var sharing = false

    private let calendar = RecapPeriod.calendar()

    var body: some View {
        ScrollView {
            if let recap {
                if recap.isEmpty {
                    ContentUnavailableView(
                        "Nothing read",
                        systemImage: "book.closed",
                        description: Text("No chapters were read this \(period.kind.noun).")
                    )
                    .padding(.top, 80)
                } else {
                    RecapSections(recap: recap, calendar: calendar)
                        .padding(.horizontal)
                        .padding(.vertical, 12)
                        .readableContentWidth()
                }
            } else {
                ProgressView().padding(.top, 80)
            }
        }
        .themedBackground()
        .navigationTitle(period.relativeTitle(calendar: calendar))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await share() }
                } label: {
                    if sharing {
                        ProgressView()
                    } else {
                        Image(systemName: "square.and.arrow.up")
                    }
                }
                .disabled(recap?.isEmpty ?? true || sharing)
                .accessibilityLabel("Share recap as image")
            }
        }
        .task { await load() }
    }

    private func load() async {
        RecapReminder.markSeen(period)
        let library = if let library {
            library
        } else {
            await RecapLibrary.load(
                database: app.database,
                calendar: calendar
            )
        }
        let period = period
        recap = await Task.detached(priority: .userInitiated) {
            library.recap(for: period, now: .now)
        }.value
    }

    /// Renders the share card with the top covers loaded first, then opens the share sheet.
    private func share() async {
        guard let recap, !sharing else { return }
        sharing = true
        defer { sharing = false }
        var covers: [Int64: UIImage] = [:]
        for series in recap.topSeries.prefix(RecapShareCard.coverCount) {
            guard let manga = recap.manga[series.mangaID], let url = manga.coverURL else { continue }
            covers[series.mangaID] = try? await ImageLoader.shared.image(
                for: url,
                referer: app.referer(sourceID: manga.source)
            )
        }
        let card = RecapShareCard(recap: recap, covers: covers, accent: palette.primary, calendar: calendar)
        let renderer = ImageRenderer(content: card)
        renderer.scale = RecapShareCard.renderScale
        renderer.proposedSize = ProposedViewSize(RecapShareCard.canvas)
        guard let image = renderer.uiImage else { return }
        let name = "\(Brand.name) \(period.kind.noun) recap \(period.title(calendar: calendar))"
        ImageExport.share(image, name: ImageExport.fileName(name, suffix: ""))
    }
}

/// The hero card: period, headline, and the three big numbers with their change.
struct RecapHeroCard: View {
    let recap: Recap
    let calendar: Calendar

    @Environment(\.palette) private var palette

    var body: some View {
        let kind = recap.period.kind
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text(kind == .week ? "WEEK RECAP" : "MONTH RECAP")
                    .font(.caption.weight(.heavy))
                    .tracking(1.2)
                    .opacity(0.85)
                if recap.isInProgress {
                    Text("In progress")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(.white.opacity(0.22), in: Capsule())
                }
                Spacer()
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(recap.period.title(calendar: calendar))
                    .font(.subheadline.weight(.semibold))
                    .opacity(0.85)
                if let headline = recap.headlines.first {
                    Label(headline.text, systemImage: headline.systemImage)
                        .font(.title3.weight(.bold))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            AdaptiveStack(verticalAlignment: .top, spacing: 10) {
                figure(
                    "\(recap.totals.chapters)",
                    recap.totals.chapters == 1 ? "chapter" : "chapters",
                    recap.badge(recap.chaptersChange)
                )
                figure(StatsView.duration(recap.totals.time), "read", recap.badge(recap.timeChange))
                figure("\(recap.totals.series)", "series", recap.badge(recap.seriesChange))
            }
        }
        .foregroundStyle(.white)
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            LinearGradient(
                colors: [palette.primary, palette.primary.blended(with: .black, ratio: 0.45)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .overlay(alignment: .topTrailing) {
                Image(systemName: recap.headlines.first?.systemImage ?? "sparkles")
                    .font(.system(size: 110, weight: .bold))
                    .foregroundStyle(.white.opacity(0.08))
                    .offset(x: 24, y: -14)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func figure(_ value: String, _ unit: String, _ change: Double?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.title2.weight(.bold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6)
            Text(unit).font(.caption.weight(.medium)).opacity(0.8)
            if let change {
                Text(RecapFormat.change(change))
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.white.opacity(0.18), in: Capsule())
                    .accessibilityLabel(RecapFormat.spokenChange(change, kind: recap.period.kind))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
