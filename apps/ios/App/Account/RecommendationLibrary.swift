import MangaCore
import MangaData
import MediaCore
import Observation
import SwiftUI
import YorinAccount

/// A recommended title that can go into the library without the user choosing anything.
enum RecommendationAddable: Equatable {
    case manga(source: Int64, url: String, title: String, cover: String?)
    case media(MediaTarget)
}

/// Where a recommendation stands against the library.
enum RecommendationStatus: Equatable {
    case inLibrary
    /// Resolves to a title in an installed source: Add puts it in the library.
    case addable(RecommendationAddable)
    /// No source match: Add opens the title, as a tap does.
    case needsOpen
}

extension RecommendedTitleOpener {
    /// The title `route(for:kind:app:)` would open, when that is a page that can be added without choosing: the
    /// recommendation's own installed source, or Stremio by IMDb id. Nil for the search fallback and AniList.
    static func addable(for item: SharedTitle, kind: String?, app: AppModel) async -> RecommendationAddable? {
        // Books have no add path here: a tap opens them (the media branch below would take them for anime).
        if kind == "book" || kind == "novel" {
            return nil
        }
        let parsed = CloudKeys.parseItem(item.itemKey)
        let source = item.sourceID ?? parsed?.source
        let url = item.url ?? parsed?.url
        if item.isManga || kind == "manga" {
            guard let source, let url, app.sources.contains(where: { $0.id == source }) else { return nil }
            return .manga(source: source, url: url, title: item.title, cover: item.cover)
        }
        let mediaKind: MediaKind = switch kind {
        case "movie": .movie
        case "tv": .tv
        default: .anime
        }
        if let source, let url {
            await app.media.start()
            let installed = await app.media.manager.installedSources().contains { $0.id == source }
            if installed || source == MediaRecord.stremioSourceID {
                return .media(MediaTarget(
                    sourceID: source, url: url, title: item.title, coverURL: item.cover, kind: mediaKind
                ))
            }
        }
        if mediaKind != .anime, let imdb = item.externalIDs["imdb"], !imdb.isEmpty {
            return .media(MediaTarget(
                sourceID: MediaRecord.stremioSourceID,
                url: StremioLibrary.entryURL(type: mediaKind == .movie ? "movie" : "series", id: imdb),
                title: item.title,
                coverURL: item.cover,
                kind: mediaKind
            ))
        }
        return nil
    }
}

/// "In library" or "Add" for recommendations, in For you and the Library row. Resolved with the contract's open
/// rule (`RecommendedTitleOpener`); Add uses the same database calls as the title page's add button, with no
/// categories (the default one) and no sheet.
@MainActor
@Observable
final class RecommendationLibrary {
    private(set) var statuses: [String: RecommendationStatus] = [:]
    private var adding: Set<String> = []

    func status(_ recommendation: AccountRecommendation) -> RecommendationStatus? {
        statuses[recommendation.id]
    }

    func isAdding(_ recommendation: AccountRecommendation) -> Bool {
        adding.contains(recommendation.id)
    }

    /// Looks up each recommendation; call again when the library changes.
    func refresh(_ recommendations: [AccountRecommendation], app: AppModel) async {
        for recommendation in recommendations {
            let status = await resolve(recommendation, app: app)
            if statuses[recommendation.id] != status {
                statuses[recommendation.id] = status
            }
        }
    }

    private func resolve(_ recommendation: AccountRecommendation, app: AppModel) async -> RecommendationStatus {
        guard let target = await RecommendedTitleOpener.addable(
            for: recommendation.item, kind: recommendation.kind, app: app
        ) else { return .needsOpen }
        switch target {
        case let .manga(source, url, _, _):
            if let manga = try? await app.database.manga(url: url, source: source), manga.favorite {
                return .inLibrary
            }
        case let .media(media):
            if let record = try? await app.database.media(sourceID: media.sourceID, url: media.url), record.favorite {
                return .inLibrary
            }
        }
        return .addable(target)
    }

    /// Adds the title to the library; true when it is there afterwards.
    @discardableResult
    func add(_ recommendation: AccountRecommendation, app: AppModel) async -> Bool {
        guard case let .addable(target)? = statuses[recommendation.id], adding.insert(recommendation.id).inserted else {
            return false
        }
        defer { adding.remove(recommendation.id) }
        do {
            switch target {
            case let .manga(source, url, title, cover):
                let manga = try await app.database.networkToLocalManga(
                    SManga(url: url, title: title, thumbnailURL: cover), source: source
                )
                guard let id = manga.id else { return false }
                try await app.database.setFavorite(mangaID: id, true)
                MediaModeStore.shared.libraryChanged()
            case let .media(media):
                var record = MediaRecord(kind: media.kind, sourceID: media.sourceID, url: media.url, title: media.title)
                record.thumbnailURL = media.coverURL
                let saved = try await app.database.networkToLocalMedia(record)
                guard let id = saved.id else { return false }
                try await app.database.setMediaFavorite(mediaID: id, true)
                MediaModeStore.shared.libraryChanged()
            }
        } catch {
            Haptics.play(.failure)
            return false
        }
        Haptics.play(.success)
        statuses[recommendation.id] = .inLibrary
        return true
    }
}

/// The mark on a recommendation: "In library", or Add (the title's page opens instead when it can't be added
/// without choosing).
struct RecommendationMark: View {
    let recommendation: AccountRecommendation
    let library: RecommendationLibrary
    /// Opens the title (the fallback for Add).
    let open: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette

    var body: some View {
        switch library.status(recommendation) {
        case .inLibrary:
            Label("In library", systemImage: "checkmark")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.green)
                .labelStyle(.titleAndIcon)
                .accessibilityIdentifier("recommendation.inLibrary")
        case .addable:
            Button {
                Task { await library.add(recommendation, app: app) }
            } label: {
                if library.isAdding(recommendation) {
                    ProgressView().controlSize(.small).frame(minWidth: 36)
                } else {
                    Text("Add").font(.subheadline.weight(.semibold)).frame(minWidth: 36)
                }
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.small)
            .tint(palette.primary)
            .accessibilityLabel("Add \(recommendation.item.title) to library")
        case .needsOpen:
            Button(action: open) {
                Text("Add").font(.subheadline.weight(.semibold)).frame(minWidth: 36)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.small)
            .tint(palette.primary)
            .accessibilityLabel("Open \(recommendation.item.title)")
        case nil:
            EmptyView()
        }
    }
}
