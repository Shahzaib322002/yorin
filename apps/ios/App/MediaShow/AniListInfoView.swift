import SwiftUI

/// A title none of the installed sources has: AniList's page in the show page's look, without episodes. "Open on
/// AniList", then Cast · Relations · Details.
struct AniListInfoView: View {
    let anilistID: Int64
    let title: String
    let cover: String?

    @Environment(AppModel.self) private var app
    @Environment(\.navigate) private var navigate
    @Environment(\.openURL) private var openURL
    @Environment(\.palette) private var basePalette
    @State private var info: ShowInfo?
    @State private var tab: ShowTab = .details
    @State private var resolving: Int64?

    private var show: AniListShow? {
        info?.anilist
    }

    private var tabs: [ShowTab] {
        var tabs: [ShowTab] = []
        if !(show?.characters ?? []).isEmpty {
            tabs.append(.cast)
        }
        if !(info?.relations ?? []).isEmpty {
            tabs.append(.relations)
        }
        tabs.append(.details)
        return tabs
    }

    var body: some View {
        let shownCover = show?.cover ?? cover
        ShowScaffold(
            title: show?.englishTitle ?? show?.title ?? title,
            hero: .blurred(show?.banner ?? shownCover),
            tabs: tabs,
            selected: $tab
        ) { _ in
            VStack(alignment: .leading, spacing: 0) {
                ShowHeader(
                    title: show?.title ?? title,
                    cover: shownCover,
                    kindLabel: ShowKind.anime.label,
                    facts: facts,
                    rating: info?.rating
                )
                .padding(.top, 16)
                ShowPrimaryCapsule(title: "Open on AniList", systemImage: "globe") {
                    openOnAniList()
                }
                .padding(.horizontal, 16)
                .padding(.top, 20)
                Text("Not on your sources yet")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                if let text = show?.description {
                    ShowDescription(text: text)
                }
            }
        } content: { tab in
            switch tab {
            case .cast:
                ShowCastTab(characters: show?.characters ?? [], names: [])
            case .relations:
                ShowRelationsTab(relations: info?.relations ?? [], resolving: resolving, open: open)
            default:
                ShowDetailsTab(details: ShowDetails(info: info, source: ShowDetails.SourceFacts()))
            }
        } overlay: {
            EmptyView()
        } menu: {
            Button("Open in browser", systemImage: "safari") { openOnAniList() }
        }
        .showKind(.anime, base: basePalette)
        .overlay {
            if info == nil {
                ProgressView()
            }
        }
        .task {
            if info == nil {
                info = await ShowInfoStore.anime(anilistID: anilistID, malID: nil, title: nil)
            }
        }
    }

    private var facts: [ShowFact] {
        ShowFacts.anime(
            year: (show?.seasonYear ?? show?.startDate?.year).map(String.init),
            format: AniListShowClient.humanize(show?.format),
            episodes: show?.episodes,
            status: show?.status,
            studio: show?.studios.first
        )
    }

    private func openOnAniList() {
        if let url = URL(string: show?.webURL ?? "https://anilist.co/anime/\(anilistID)") {
            openURL(url)
        }
    }

    private func open(_ relation: ShowRelation) {
        Haptics.play(.press)
        resolving = relation.anilistID
        Task {
            let match = await RelationFinder.find(relation, preferredSourceID: nil, media: app.media)
            resolving = nil
            if let match {
                navigate(.mediaDetail(MediaTarget(
                    sourceID: match.sourceID,
                    url: match.item.url,
                    title: match.item.title,
                    coverURL: match.item.cover
                )))
            } else {
                navigate(.mediaAniList(id: relation.anilistID, title: relation.title, cover: relation.cover))
            }
        }
    }
}
