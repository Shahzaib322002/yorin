import SwiftUI

/// An AniList title's info page: the banner fading into the background with the cover over it, the titles and one
/// facts line, then Watch (matched) or Find on sources, Add to Plan to watch, the next episode, genres and the
/// description.
struct CatalogInfoView: View {
    @State private var media: CatalogMedia

    @Environment(AppModel.self) private var app
    @Environment(\.navigate) private var navigate
    @Environment(\.palette) private var palette
    @State private var match: CatalogMatch?
    @State private var checkedMatch = false
    @State private var choosing = false
    @State private var expanded = false
    @State private var banner: UIImage?
    @State private var adding = false

    init(media: CatalogMedia) {
        _media = State(initialValue: media)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                VStack(alignment: .leading, spacing: 18) {
                    actions
                    details
                }
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 32)
            }
        }
        .ignoresSafeArea(edges: .top)
        .themedBackground()
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if let url = URL(string: "https://anilist.co/anime/\(media.id)") {
                    ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }
                        .accessibilityLabel("Share")
                }
            }
        }
        .sheet(isPresented: $choosing) {
            MatchSearchSheet(media: media) { picked in
                match = picked
                navigate(.mediaDetail(picked.target))
            }
        }
        .task {
            match = await CatalogMatcher(app: app).stored(media)
            checkedMatch = true
            if media.description == nil, let full = try? await AniListCatalogClient.shared.media(id: media.id) {
                media = full
            }
        }
        .task(id: media.banner ?? media.cover) { banner = await MediaImages.load(media.banner ?? media.cover) }
        .accessibilityIdentifier("catalog.info")
    }

    private var header: some View {
        ZStack(alignment: .bottomLeading) {
            Color.clear
                .frame(height: 260)
                .overlay {
                    if let banner {
                        Image(uiImage: banner)
                            .resizable()
                            .scaledToFill()
                            .blur(radius: media.banner == nil ? 24 : 0)
                    } else {
                        MediaPlaceholder(seed: media.title, systemImage: "")
                    }
                }
                .clipped()
                .overlay {
                    LinearGradient(
                        colors: [.clear, palette.background.opacity(0.6), palette.background],
                        startPoint: .center,
                        endPoint: .bottom
                    )
                }
            HStack(alignment: .bottom, spacing: 16) {
                MediaPoster(title: media.title, coverURL: media.cover, cornerRadius: 10)
                    .frame(width: 120)
                    .coverFrame(cornerRadius: 10)
                    .shadow(color: .black.opacity(0.25), radius: 12, y: 6)
                VStack(alignment: .leading, spacing: 4) {
                    Text(media.title)
                        .font(.title2.weight(.bold))
                        .lineLimit(3)
                        .accessibilityAddTraits(.isHeader)
                    if let subtitle = media.subtitle {
                        Text(subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                    }
                    Text(media.factsLine())
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(.bottom, 4)
            }
            .padding(.horizontal, 20)
            .offset(y: 70)
        }
        .padding(.bottom, 70)
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let match {
                Button {
                    navigate(.mediaDetail(match.target))
                } label: {
                    Label("Watch", systemImage: "play.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("catalog.watch")
                HStack(spacing: 4) {
                    Text("Matched on \(match.sourceName)").foregroundStyle(.secondary)
                    Text("·").foregroundStyle(.tertiary)
                    Button("Change") { choosing = true }
                        .foregroundStyle(palette.primary)
                }
                .font(.footnote)
                .frame(maxWidth: .infinity)
            } else if checkedMatch {
                Text("None of your installed sources has this title yet.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button {
                    choosing = true
                } label: {
                    Label("Find on sources", systemImage: "magnifyingglass").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("catalog.find")
            }
            Button {
                adding = true
                Task {
                    await CatalogOpenerAddToPlan.run(media, app: app)
                    adding = false
                }
            } label: {
                Label("Add to Plan to watch", systemImage: "plus").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .disabled(adding)
        }
        .controlSize(.large)
        .buttonBorderShape(.capsule)
        .font(.headline)
    }

    @ViewBuilder
    private var details: some View {
        if let episode = media.nextEpisode, let airingAt = media.nextAiringAt {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                Text(MediaCountdown.text(episode: episode, airingAt: airingAt, now: context.date))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.primary)
            }
        }
        if !media.genres.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(media.genres, id: \.self) { genre in
                        Text(genre)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(.primary.opacity(0.07)))
                    }
                }
            }
        }
        if let description = media.description, !description.isEmpty {
            Text(description)
                .font(.body)
                .lineLimit(expanded ? nil : 5)
                .onTapGesture { withAnimation(.snappy) { expanded.toggle() } }
                .accessibilityHint(expanded ? "" : "Shows the whole description")
        }
    }
}

/// "Add to Plan to watch" with its toast, shared by the info page and the catalog opener.
@MainActor
enum CatalogOpenerAddToPlan {
    static func run(_ media: CatalogMedia, app: AppModel) async {
        let result = await CatalogLibrary(app: app).addToPlanToWatch(media)
        Haptics.play(result == .notFound ? .failure : .success)
        app.mediaTracking.toasts.show(result.message(media.title), style: result == .notFound ? .failure : .success)
    }
}
