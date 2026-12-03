import MangaData
import SwiftUI

/// "Surprise me": a random series worth starting or getting back to, favouring ones with more
/// chapters waiting.
enum SurpriseLogic {
    enum Reason: Equatable {
        case planToRead
        /// Read before, then left for `days`.
        case stalled(days: Int)
        case notStarted

        var title: String {
            switch self {
            case .planToRead: "On your plan-to-read list"
            case let .stalled(days): days >= 60 ? "You stopped reading \(days / 30) months ago"
                : "You haven't read it in \(days) days"
            case .notStarted: "In your library, never started"
            }
        }

        var systemImage: String {
            switch self {
            case .planToRead: "bookmark.fill"
            case .stalled: "moon.zzz.fill"
            case .notStarted: "sparkles"
            }
        }
    }

    struct Candidate: Equatable, Identifiable {
        let item: LibraryManga
        let reason: Reason
        var id: Int64 {
            item.id
        }

        /// More unread chapters, more likely; the boost levels off so huge series don't always win.
        var weight: Double {
            1 + Double(min(item.unread, 200)).squareRoot() * 3
        }

        var why: String {
            let waiting = item.unread == 1 ? "1 chapter waiting" : "\(item.unread) chapters waiting"
            return "\(reason.title) · \(waiting)"
        }
    }

    /// Series with unread chapters that are planned on a tracker, stalled, or never started.
    static func candidates(
        _ items: [LibraryManga],
        tracks: [Int64: [LibraryTrack]],
        stalledDays: Int,
        now: Millis
    ) -> [Candidate] {
        items.compactMap { item in
            guard item.unread > 0 else { return nil }
            switch TrackStatusBadge.summary(tracks[item.id] ?? []) {
            case .planToRead: return Candidate(item: item, reason: .planToRead)
            // Given up on, or done with on the tracker: not a good surprise.
            case .dropped, .completed: return nil
            default: break
            }
            if LibraryLogic.isStalled(item, days: stalledDays, now: now) {
                return Candidate(item: item, reason: .stalled(days: Int((now - item.lastRead) / 86_400_000)))
            }
            if item.read == 0, item.lastRead == 0 {
                return Candidate(item: item, reason: .notStarted)
            }
            return nil
        }
    }

    /// A weighted random pick, skipping `excluding` unless nothing else is left.
    static func pick(
        _ candidates: [Candidate],
        excluding: Set<Int64> = [],
        using generator: inout some RandomNumberGenerator
    ) -> Candidate? {
        let fresh = candidates.filter { !excluding.contains($0.id) }
        let pool = fresh.isEmpty ? candidates : fresh
        let total = pool.reduce(0) { $0 + $1.weight }
        guard total > 0 else { return nil }
        var target = Double.random(in: 0 ..< total, using: &generator)
        for candidate in pool {
            target -= candidate.weight
            if target < 0 {
                return candidate
            }
        }
        return pool.last
    }
}

/// The surprise card: the picked series' cover, why it was picked, and Read / Another one.
struct SurpriseMeView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.navigate) private var navigate
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @State private var candidates: [SurpriseLogic.Candidate] = []
    @State private var current: SurpriseLogic.Candidate?
    @State private var seen: Set<Int64> = []
    @State private var loaded = false

    var body: some View {
        ScrollView {
            if let current {
                card(current)
                    .id(current.id)
                    .transition(.asymmetric(
                        insertion: .scale(scale: 0.9).combined(with: .opacity),
                        removal: .opacity
                    ))
            } else if loaded {
                ContentUnavailableView(
                    "Nothing to pick from",
                    systemImage: "dice",
                    description: Text("Series you plan to read, haven't started or left for a while show up here.")
                )
                .padding(.top, 60)
            } else {
                ProgressView().padding(.top, 80)
            }
        }
        .themedBackground()
        .navigationTitle("Surprise me")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard !loaded else { return }
            await load()
        }
    }

    private func card(_ candidate: SurpriseLogic.Candidate) -> some View {
        let card = palette.card(dark: colorScheme == .dark)
        let manga = candidate.item.manga
        return VStack(spacing: 16) {
            Button { navigate(.manga(id: candidate.id)) } label: {
                CoverImage(url: manga.coverURL, referer: app.referer(sourceID: manga.source), cornerRadius: 12)
                    .frame(width: 180)
                    .shadow(color: .black.opacity(0.25), radius: 12, y: 6)
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel("Open \(manga.displayTitle)")
            Text(manga.displayTitle)
                .font(.title2.weight(.bold))
                .multilineTextAlignment(.center)
            Label(candidate.reason.title, systemImage: candidate.reason.systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.readableAccent(on: card))
            Text(candidate.item.unread == 1 ? "1 chapter waiting" : "\(candidate.item.unread) chapters waiting")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button {
                    Task { await read(candidate) }
                } label: {
                    Label("Read", systemImage: "book.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .foregroundStyle(palette.onPrimary)
                Button {
                    another()
                } label: {
                    Label("Another one", systemImage: "dice").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(candidates.count < 2)
            }
            .controlSize(.large)
        }
        .padding(20)
        .frame(maxWidth: 420)
        .background(card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .padding(16)
    }

    private func load() async {
        let items = await (try? app.database.library()) ?? []
        let tracks = await (try? app.database.libraryTracks()) ?? [:]
        candidates = SurpriseLogic.candidates(
            items,
            tracks: tracks,
            stalledDays: LibraryInsightsSettings.shared.stalledDays,
            now: .now
        )
        loaded = true
        another()
    }

    private func another() {
        var generator = SystemRandomNumberGenerator()
        if seen.count >= candidates.count {
            seen = current.map { [$0.id] } ?? []
        }
        let next = SurpriseLogic.pick(candidates, excluding: seen, using: &generator)
        Haptics.play(.selection)
        withAnimation(.snappy) { current = next }
        if let next {
            seen.insert(next.id)
        }
    }

    private func read(_ candidate: SurpriseLogic.Candidate) async {
        let stored = await (try? app.database.chapters(mangaID: candidate.id)) ?? []
        let chapters = ScanlatorFilter.visible(stored, manga: candidate.item.manga)
        if let chapter = ChapterList.nextToRead(chapters), let id = chapter.id {
            navigate(.reader(mangaID: candidate.id, chapterID: id))
        } else {
            navigate(.manga(id: candidate.id))
        }
    }
}
