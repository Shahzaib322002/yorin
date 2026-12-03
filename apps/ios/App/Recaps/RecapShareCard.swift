import SwiftUI

/// A recap as a picture to share: drawn on a 360 × 450 point canvas and rendered at 3× (a
/// 1080 × 1350 post). Covers come in as loaded images, as `ImageRenderer` can't wait for them.
struct RecapShareCard: View {
    let recap: Recap
    let covers: [Int64: UIImage]
    let accent: Color
    let calendar: Calendar

    static let canvas = CGSize(width: 360, height: 450)
    static let renderScale: CGFloat = 3
    static let coverCount = 5

    var body: some View {
        let dark = accent.blended(with: .black, ratio: 0.6)
        VStack(alignment: .leading, spacing: 14) {
            header
            if let headline = recap.headlines.first {
                Label(headline.text, systemImage: headline.systemImage)
                    .font(.system(size: 19, weight: .bold, design: .rounded))
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            }
            numbers
            coverStrip
            Spacer(minLength: 0)
            HStack(alignment: .bottom, spacing: 12) {
                RecapDayBars(days: recap.days, tint: .white.opacity(0.9), height: 38)
                if !recap.genres.isEmpty {
                    VStack(alignment: .trailing, spacing: 3) {
                        ForEach(recap.genres.prefix(3)) { genre in
                            Text(genre.name)
                                .font(.system(size: 10, weight: .semibold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2.5)
                                .background(.white.opacity(0.16), in: Capsule())
                        }
                    }
                    .frame(width: 110, alignment: .trailing)
                }
            }
        }
        .foregroundStyle(.white)
        .padding(22)
        .frame(width: Self.canvas.width, height: Self.canvas.height, alignment: .topLeading)
        .background {
            LinearGradient(colors: [accent, dark], startPoint: .topLeading, endPoint: .bottomTrailing)
                .overlay(alignment: .topTrailing) {
                    Circle().fill(.white.opacity(0.07)).frame(width: 260).offset(x: 110, y: -120)
                }
        }
        .environment(\.colorScheme, .dark)
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(recap.period.kind == .week ? "MY WEEK IN MANGA" : "MY MONTH IN MANGA")
                    .font(.system(size: 11, weight: .heavy))
                    .tracking(1.3)
                    .opacity(0.8)
                Text(recap.period.title(calendar: calendar))
                    .font(.system(size: 15, weight: .semibold))
            }
            Spacer()
            BrandMark(tint: .white.opacity(0.95), size: 22)
                .foregroundStyle(.white)
        }
    }

    private var numbers: some View {
        HStack(spacing: 8) {
            number(
                "\(recap.totals.chapters)",
                recap.totals.chapters == 1 ? "chapter" : "chapters",
                recap.badge(recap.chaptersChange)
            )
            number(StatsView.duration(recap.totals.time), "read", recap.badge(recap.timeChange))
            number("\(recap.totals.series)", "series", recap.badge(recap.seriesChange))
        }
    }

    private func number(_ value: String, _ unit: String, _ change: Double?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(.system(size: 26, weight: .bold, design: .rounded).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            HStack(spacing: 4) {
                Text(unit).font(.system(size: 11, weight: .medium)).opacity(0.8)
                if let change {
                    Text(RecapFormat.change(change)).font(.system(size: 10, weight: .bold).monospacedDigit())
                        .opacity(0.9)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var coverStrip: some View {
        HStack(alignment: .bottom, spacing: 8) {
            ForEach(Array(recap.topSeries.prefix(Self.coverCount).enumerated()), id: \.element.id) { rank, series in
                VStack(spacing: 4) {
                    CardCoverArt(
                        image: covers[series.mangaID],
                        width: rank == 0 ? 64 : 52,
                        radius: 8,
                        tint: .white.opacity(0.22)
                    )
                    Text("\(series.chapters) ch")
                        .font(.system(size: 9, weight: .semibold).monospacedDigit())
                        .opacity(0.8)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
