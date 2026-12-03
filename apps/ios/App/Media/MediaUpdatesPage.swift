import MangaData
import SwiftUI

/// New episodes by when a refresh found them: Today, Yesterday, This week, Earlier (two weeks at most).
enum MediaUpdateDays {
    enum Section: String, CaseIterable {
        case today = "Today"
        case yesterday = "Yesterday"
        case thisWeek = "This week"
        case earlier = "Earlier"
    }

    struct Group: Equatable {
        let section: Section
        let items: [MediaUpdateItem]
    }

    /// How far back Updates looks.
    static let windowDays = 14

    static func since(now: Date = Date(), calendar: Calendar = .current) -> Millis {
        let start = calendar.date(byAdding: .day, value: -windowDays, to: calendar.startOfDay(for: now)) ?? now
        return Millis(start.timeIntervalSince1970 * 1000)
    }

    static func section(fetched: Millis, now: Date = Date(), calendar: Calendar = .current) -> Section {
        let date = Date(timeIntervalSince1970: Double(fetched) / 1000)
        let days = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: date),
            to: calendar.startOfDay(for: now)
        )
        .day ?? 0
        switch days {
        case ...0: return .today
        case 1: return .yesterday
        case 2 ... 6: return .thisWeek
        default: return .earlier
        }
    }

    /// Sections in order, newest first inside each; empty sections are left out.
    static func group(_ items: [MediaUpdateItem], now: Date = Date(), calendar: Calendar = .current) -> [Group] {
        let grouped = Dictionary(grouping: items) {
            section(fetched: $0.episode.dateFetch, now: now, calendar: calendar)
        }
        return Section.allCases.compactMap { section in
            guard let members = grouped[section], !members.isEmpty else { return nil }
            return Group(section: section, items: members.sorted { lhs, rhs in
                lhs.episode.dateFetch != rhs.episode.dateFetch
                    ? lhs.episode.dateFetch > rhs.episode.dateFetch
                    : lhs.episode.episodeNumber > rhs.episode.episodeNumber
            })
        }
    }
}

/// Recents › Updates in a media mode: "Upcoming" countdowns from AniList, then the new episodes by day.
struct MediaUpdatesPage: View {
    let mode: MediaMode
    let updates: [MediaUpdateItem]
    let upcoming: [MediaAiring]
    let loaded: Bool
    let play: (MediaUpdateItem) -> Void

    @Environment(\.navigate) private var navigate

    var body: some View {
        if !upcoming.isEmpty {
            upcomingSection
        }
        if loaded, updates.isEmpty {
            ContentUnavailableView(
                "No new episodes",
                systemImage: "sparkles.tv",
                description: Text("New episodes of titles in your library show up here. Pull down to check now.")
            )
            .padding(.top, upcoming.isEmpty ? 40 : 8)
        } else if !updates.isEmpty {
            MediaSectionHeader(title: "New episodes", systemImage: "sparkles.tv")
            ForEach(MediaUpdateDays.group(updates), id: \.section) { group in
                VStack(alignment: .leading, spacing: 8) {
                    Text(group.section.rawValue)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)
                        .padding(.horizontal, 16)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(group.items) { item in
                        Button {
                            play(item)
                        } label: {
                            MediaUpdateRow(item: item)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("Details", systemImage: "info.circle") { navigate(.mediaDetail(item.target)) }
                        }
                    }
                }
            }
        }
    }

    private var upcomingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            MediaSectionHeader(title: "Upcoming", systemImage: "calendar.badge.clock")
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    ForEach(upcoming) { airing in
                        NavigationLink(value: Route.mediaDetail(airing.target)) {
                            MediaUpcomingCard(airing: airing)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
        .accessibilityIdentifier("media.upcoming")
    }
}

/// A poster thumb with "E12 in 2d 4h", updating every minute.
struct MediaUpcomingCard: View {
    let airing: MediaAiring

    var body: some View {
        HStack(spacing: 10) {
            MediaPoster(title: airing.title, coverURL: airing.coverURL, cornerRadius: 6)
                .frame(width: 44, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(airing.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    Text(MediaCountdown.text(episode: airing.episode, airingAt: airing.airingAt, now: context.date))
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.tint)
                }
                Text(airing.airingAt, format: .dateTime.weekday(.abbreviated).hour().minute())
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(width: 150, alignment: .leading)
        }
        .padding(10)
        .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// A new episode: its 16:9 still (or the poster), the title, "E13 · Episode name" and when it was found.
struct MediaUpdateRow: View {
    let item: MediaUpdateItem

    var body: some View {
        HStack(spacing: 12) {
            MediaStill(url: item.episode.previewURL ?? item.media.thumbnailURL, seed: item.media.title, cornerRadius: 8)
                .frame(width: 128)
                .overlay(alignment: .topLeading) {
                    if !item.episode.seen {
                        Text("NEW")
                            .font(.system(size: 9, weight: .heavy))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(.tint, in: Capsule())
                            .padding(5)
                    }
                }
                .opacity(item.episode.seen ? 0.55 : 1)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.media.displayTitle).font(.subheadline.weight(.semibold)).lineLimit(2)
                Text(caption).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if item.episode.seen {
                    Label("Watched", systemImage: "checkmark.circle.fill").font(.caption2).foregroundStyle(.green)
                }
            }
            Spacer()
            Text(Date(timeIntervalSince1970: Double(item.episode.dateFetch) / 1000), style: .time)
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 16)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var caption: String {
        let label = item.media.kind == .movie
            ? "Movie"
            : MediaTimeText.episodeLabel(number: item.episode.episodeNumber, season: item.episode.seasonNumber)
        let name = item.episode.name.trimmingCharacters(in: .whitespaces)
        let repeats = name.isEmpty || name.lowercased() == "episode \(label.split(separator: "E").last ?? "")"
        return repeats ? label : "\(label) · \(name)"
    }
}

extension MediaUpdateItem {
    var target: MediaTarget {
        MediaTarget(
            sourceID: media.sourceID,
            url: media.url,
            title: media.title,
            coverURL: media.thumbnailURL,
            kind: media.kind
        )
    }
}

@MainActor
extension MediaPlaybackBuilder {
    /// Plays a new episode from Updates, with the entry's stored episodes around it.
    static func play(_ item: MediaUpdateItem, app: AppModel, incognito: Bool) async throws -> PresentedPlayback {
        let database = app.database
        let mediaID = item.media.id ?? 0
        let records = try await database.episodes(mediaID: mediaID)
        guard let host = await app.media.host(for: item.media.sourceID) else {
            throw MediaPlaybackError.sourceMissing(app.media.sourceName(id: item.media.sourceID))
        }
        let ids = await (try? database.externalIDs(mediaID: mediaID)) ?? [:]
        let options = Options(
            startEpisodeID: item.episode.id,
            malID: ids[MediaExternalProvider.mal].flatMap(Int.init),
            preferredKind: PlayerSettings.shared.preferredKind,
            incognito: incognito
        )
        let session = try session(
            media: item.media,
            episodes: records,
            options: options,
            store: MediaPlaybackStore(database: database),
            loader: loader(host: host)
        )
        return PresentedPlayback(session: withLibraryRefresh(session))
    }
}
