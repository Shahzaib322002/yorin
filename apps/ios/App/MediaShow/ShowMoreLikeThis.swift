import MangaData
import SwiftUI

/// More like this: a 3-column poster grid (gap 10) with the title and year under each. A tap opens that title's
/// page, resolving its IMDb id first (a spinner on the poster meanwhile).
struct ShowMoreLikeThisTab: View {
    let titles: [ShowSimilarTitle]?
    let loading: Bool
    let open: (ShowSimilarTitle) -> Void
    var resolving: String?

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: 3)

    var body: some View {
        if let titles, !titles.isEmpty {
            LazyVGrid(columns: columns, spacing: 16) {
                ForEach(titles) { title in
                    Button {
                        open(title)
                    } label: {
                        cell(title)
                    }
                    .buttonStyle(.plain)
                    .disabled(resolving != nil)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
        } else if loading || titles == nil {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.top, 40)
        } else {
            Text("Nothing similar found yet")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.top, 40)
        }
    }

    private func cell(_ title: ShowSimilarTitle) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            MediaPoster(title: title.title, coverURL: title.posterURL, cornerRadius: 8)
                .overlay {
                    if resolving == title.id {
                        ProgressView()
                            .padding(10)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                }
            Text(title.title)
                .font(.caption.weight(.medium))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            if let year = title.year {
                Text(String(year)).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Where More like this comes from when TMDB has nothing: Trakt's related titles (no login needed), with Stremio's
/// public poster service for the art.
@MainActor
enum ShowSimilarLoader {
    static func related(app: AppModel, imdbID: String, movie: Bool) async -> [ShowSimilarTitle] {
        let related = await app.tvTracking.related(imdbID: imdbID, movie: movie)
        return related.map { item in
            ShowSimilarTitle(
                id: "imdb:\(item.imdbID)",
                title: item.title,
                year: item.year,
                posterURL: StremioPosters.poster(imdbID: item.imdbID),
                isMovie: item.type == "movie",
                imdbID: item.imdbID
            )
        }
    }

    /// The Stremio item to open for a similar title (TMDB titles look their IMDb id up first).
    static func target(for title: ShowSimilarTitle) async -> MediaTarget? {
        var imdb = title.imdbID
        if imdb == nil, let tmdb = title.tmdb {
            imdb = await TMDBClient.imdbID(of: tmdb)
        }
        guard let imdb else { return nil }
        return MediaTarget(
            sourceID: MediaRecord.stremioSourceID,
            url: "\(title.isMovie ? "movie" : "series")/\(imdb)",
            title: title.title,
            coverURL: title.posterURL ?? StremioPosters.poster(imdbID: imdb),
            kind: title.isMovie ? .movie : .tv
        )
    }
}

/// Stremio's public image service (metahub), which Cinemeta's own posters point at.
enum StremioPosters {
    static func poster(imdbID: String) -> String {
        "https://images.metahub.space/poster/medium/\(imdbID)/img"
    }

    static func background(imdbID: String) -> String {
        "https://images.metahub.space/background/medium/\(imdbID)/img"
    }
}
