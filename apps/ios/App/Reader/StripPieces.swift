import MangaData
import SwiftUI
import UIKit

/// What the long strip's transition card says about the next chapter.
enum ChapterHandoff {
    enum Availability: Equatable {
        case downloaded, onDevice, online
    }

    /// A chapter's short name: "Ch 41" (or "Ch 41.5") when it has a number, else its name.
    static func shortName(number: Double, name: String) -> String {
        guard number > 0 else { return name }
        let rounded = (number * 100).rounded() / 100
        let text = rounded == rounded.rounded()
            ? String(Int(rounded))
            : String(format: "%g", rounded)
        return "Ch \(text)"
    }

    /// "Next: Ch 41 · Downloaded · 64 pages · ~6 min", "Next: Ch 41 · Not downloaded", or
    /// "No next chapter".
    static func nextLine(next: String?, availability: Availability, pages: Int?, estimate: String? = nil) -> String {
        guard let next else { return "No next chapter" }
        var parts = ["Next: \(next)"]
        switch availability {
        case .downloaded: parts.append("Downloaded")
        case .onDevice: parts.append("On device")
        case .online: parts.append("Not downloaded")
        }
        if let pages, pages > 0 {
            parts.append(pages == 1 ? "1 page" : "\(pages) pages")
        }
        if let estimate {
            parts.append(estimate)
        }
        return parts.joined(separator: " · ")
    }

    /// The finished line above it: "Finished Ch 40".
    static func finishedLine(_ name: String) -> String {
        "Finished \(name)"
    }
}

/// The long strip's chapter transition: a slim card between the end of one chapter and the start
/// of the next, which follows straight on below it (loaded as the reader nears the end), so
/// reading carries on without a tap. It says what comes next, whether it is downloaded and how
/// many pages it has, warns of missing chapters, and offers a retry when the next chapter failed.
struct StripTransitionCard: View {
    let model: ReaderModel
    let from: ChapterRecord
    let to: ChapterRecord?

    /// The card's place in the strip, in points.
    static let height: CGFloat = 176

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var celebrating = false
    @State private var burst = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                FinishedMark(celebrating: celebrating, burst: burst)
                    .font(.footnote)
                    .foregroundStyle(.green)
                    .accessibilityHidden(true)
                Text(ChapterHandoff.finishedLine(name(from)))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.6))
            }
            nextRow
            if to == nil {
                QueueNextOffer(manga: model.manga)
            }
            if let to {
                let missing = ReaderModel.missingChapters(from: from, to: to)
                if missing > 0 {
                    Label(
                        missing == 1 ? "1 chapter may be missing" : "\(missing) chapters may be missing",
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.caption)
                    .foregroundStyle(.orange)
                }
                status(of: to)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .foregroundStyle(.white)
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .frame(maxWidth: 520, alignment: .leading)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.1))
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("strip-transition")
        .onAppear(perform: celebrate)
    }

    private func name(_ chapter: ChapterRecord) -> String {
        ChapterHandoff.shortName(number: chapter.chapterNumber, name: chapter.name)
    }

    private var nextRow: some View {
        let handoff = to.map { model.handoff(for: $0) }
        return HStack(spacing: 10) {
            Image(systemName: to == nil ? "flag.checkered"
                : handoff?.availability == .online ? "icloud.and.arrow.down" : "arrow.down.circle.fill")
                .font(.headline)
                .foregroundStyle(to == nil ? .gray : .blue)
                .accessibilityHidden(true)
            Text(ChapterHandoff.nextLine(
                next: to.map(name),
                availability: handoff?.availability ?? .online,
                pages: handoff?.pages,
                estimate: to == nil ? nil : ReadingPaceStore.shared.label(
                    pages: handoff?.pages ?? ChapterTimeEstimate.medianPages(model.loadedPageCounts.values)
                )
            ))
            .font(.subheadline.weight(.semibold))
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func status(of next: ChapterRecord) -> some View {
        if let id = next.id, let message = model.chapterErrors[id] {
            HStack(spacing: 10) {
                Text(message).font(.caption).foregroundStyle(.gray)
                Spacer(minLength: 4)
                Button("Retry", systemImage: "arrow.clockwise") { model.retryChapter(next) }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        } else if model.isLoaded(next) {
            Label("Keep scrolling", systemImage: "chevron.down")
                .font(.caption)
                .foregroundStyle(.gray)
        } else {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small).tint(.white)
                Text("Loading pages…").font(.caption).foregroundStyle(.gray)
            }
        }
    }

    /// A success tap and the checkmark's pop, the first time this chapter's end is reached.
    private func celebrate() {
        guard model.celebrateFinishing(from) else {
            celebrating = true
            return
        }
        Haptics.play(.success)
        if reduceMotion {
            celebrating = true
        } else {
            withAnimation(Motion.bouncy.delay(0.1)) { celebrating = true }
            burst += 1
        }
    }
}

extension ReaderModel {
    /// The page counts of the chapters in the reader, by chapter ID: the series' typical length
    /// for a next chapter whose own is not known yet.
    var loadedPageCounts: [Int64: Int] {
        var counts: [Int64: Int] = [:]
        for case let .page(page) in items {
            counts[page.chapterID, default: 0] += 1
        }
        return counts
    }
}
