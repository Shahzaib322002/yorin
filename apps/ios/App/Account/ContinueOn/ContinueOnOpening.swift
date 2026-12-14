import MangaData
import MediaCore
import Observation
import SwiftUI
import YorinAccount

/// A manga whose source this device doesn't have: the sheet that offers Install or Find on another source.
struct MissingSource: Identifiable {
    let item: ContinueOnCenter.Item
    let target: Handoff.Target

    var id: String {
        item.id
    }

    var sourceName: String {
        let name = item.card.record.source?.name ?? ""
        return name.isEmpty ? "This source" : name
    }
}

/// Taps on a Continue on card: opens the reader at the other device's page, or the player at its position.
@MainActor
@Observable
final class ContinueOnOpening {
    var playback: PresentedPlayback?
    var missing: MissingSource?
    /// The card being opened, for its spinner.
    private(set) var opening: String?

    func open(_ item: ContinueOnCenter.Item, app: AppModel, incognito: Bool, navigate: NavigateAction) {
        guard opening == nil else { return }
        opening = item.id
        Task {
            defer { opening = nil }
            switch item.card.record.kind {
            case .manga, .novel: await openReading(item, app: app, navigate: navigate)
            case .media: await openMedia(item, app: app, incognito: incognito, navigate: navigate)
            }
        }
    }

    // MARK: Manga

    /// The handoff target for a reading record: its source and URL from the item key, its chapter from the unit key.
    static func target(for record: NowPlayingRecord) -> Handoff.Target? {
        guard let parsed = CloudKeys.parseItem(record.itemKey), parsed.manga else { return nil }
        return Handoff.Target(
            source: parsed.source,
            url: parsed.url,
            title: record.title ?? parsed.url,
            thumbnail: record.cover,
            chapterURL: record.unitKey.hasPrefix("ch:") ? String(record.unitKey.dropFirst(3)) : nil,
            page: Int(record.position)
        )
    }

    private func openReading(_ item: ContinueOnCenter.Item, app: AppModel, navigate: NavigateAction) async {
        guard let target = Self.target(for: item.card.record) else { return }
        guard app.catalog(id: target.source) != nil else {
            missing = MissingSource(item: item, target: target)
            return
        }
        do {
            let found = try await app.continuity.resolve(target, app: app)
            if let chapterID = found.chapterID {
                if let page = target.page {
                    app.continuity.setResumePage(page, chapterID: chapterID)
                }
                navigate(.reader(mangaID: found.mangaID, chapterID: chapterID))
            } else {
                navigate(.manga(id: found.mangaID))
            }
        } catch {
            app.continuity.open(.globalSearch(query: target.title))
        }
    }

    /// "Find on another source": the manga is made here from the record, and the migrate flow takes it from there.
    func findElsewhere(_ missing: MissingSource, app: AppModel, navigate: NavigateAction) {
        self.missing = nil
        Task {
            guard let found = try? await app.continuity.resolve(
                Handoff.Target(
                    source: missing.target.source,
                    url: missing.target.url,
                    title: missing.target.title,
                    thumbnail: missing.target.thumbnail
                ),
                app: app
            ) else {
                navigate(.globalSearch(query: missing.target.title))
                return
            }
            navigate(.migrateManga(id: found.mangaID))
        }
    }

    /// "Install <Source>": the sources page with the name searched.
    func install(_ missing: MissingSource, navigate: NavigateAction) {
        self.missing = nil
        navigate(.mangaSourcesSearch(missing.sourceName))
    }

    // MARK: Media

    // swiftlint:disable:next function_body_length
    private func openMedia(
        _ item: ContinueOnCenter.Item,
        app: AppModel,
        incognito: Bool,
        navigate: NavigateAction
    ) async {
        let record = item.card.record
        guard let parsed = CloudKeys.parseItem(record.itemKey), !parsed.manga else { return }
        let position = item.card.position(at: app.nowPlaying.serverNowMs)
        let title = record.title ?? parsed.url
        guard let media = try? await app.database.media(sourceID: parsed.source, url: parsed.url),
              let mediaID = media.id
        else {
            // Not in this library: look for the title on the sources this device has.
            navigate(.globalSearch(query: title))
            return
        }
        let target = MediaTarget(
            sourceID: media.sourceID,
            url: media.url,
            title: media.title,
            coverURL: media.thumbnailURL,
            kind: media.kind
        )
        let episodes = (try? await app.database.episodes(mediaID: mediaID)) ?? []
        guard let episode = episodes.first(where: {
            CloudKeys.episode(
                kind: media.kind,
                season: $0.seasonNumber,
                mediaSeason: media.seasonNumber,
                number: $0.episodeNumber
            ) == record.unitKey
        }) else {
            navigate(.mediaDetail(target))
            return
        }
        do {
            try await CardPlay.press(
                media: media,
                episodeID: episode.id,
                target: target,
                app: app,
                navigate: navigate,
                present: { [weak self] presented in self?.playback = presented }
            ) {
                try await MediaPlaybackBuilder.resume(
                    media: media,
                    episode: episode,
                    app: app,
                    incognito: incognito,
                    startPositionMs: position
                )
            }
        } catch MediaPlaybackError.sourceMissing {
            await openOnOtherProvider(
                item,
                media: media,
                episode: episode,
                target: target,
                position: position,
                app: app,
                navigate: navigate
            )
        } catch {
            navigate(.mediaDetail(target))
        }
    }

    /// The title's source isn't installed here: its position is kept as this episode's saved one, and the title page
    /// opens on Where to watch, which plays from the providers this device has.
    // swiftlint:disable:next function_parameter_count
    private func openOnOtherProvider(
        _ item: ContinueOnCenter.Item,
        media: MediaRecord,
        episode: MediaEpisodeRecord,
        target: MediaTarget,
        position: Int64,
        app: AppModel,
        navigate: NavigateAction
    ) async {
        let record = item.card.record
        if let id = episode.id, position > 0 {
            try? await app.database.saveProgress(
                episodeID: id,
                MediaProgress(positionMs: position, durationMs: max(episode.durationMs, record.length))
            )
        }
        let original = record.source?.name ?? app.media.sourceName(id: media.sourceID)
        PendingPlayAsk.shared.request = PendingPlayAsk.Request(
            sourceID: target.sourceID,
            url: target.url,
            episodeID: episode.id,
            note: "\(original) isn’t installed here. Pick where to continue from \(WatchContinueHint.clock(position))."
        )
        navigate(.mediaDetail(target))
    }
}

/// Presents what a Continue on tap needs: the player and the missing-source sheet.
struct ContinueOnPresenter: ViewModifier {
    @Bindable var opening: ContinueOnOpening
    @Environment(AppModel.self) private var app
    @Environment(\.navigate) private var navigate

    func body(content: Content) -> some View {
        content
            .mediaPlayback($opening.playback)
            .sheet(item: $opening.missing) { missing in
                MissingSourceSheet(
                    missing: missing,
                    install: { opening.install(missing, navigate: navigate) },
                    find: { opening.findElsewhere(missing, app: app, navigate: navigate) },
                    notNow: { opening.missing = nil }
                )
                .presentationDetents([.height(420), .large])
                .formSheetSizing()
            }
    }
}

/// "<Source> isn’t installed here" (the approved board, `docs/design/continue-on/TitleHint.dc.html`).
struct MissingSourceSheet: View {
    let missing: MissingSource
    let install: () -> Void
    let find: () -> Void
    let notNow: () -> Void

    @Environment(\.palette) private var palette

    private var body1: String {
        let record = missing.item.card.record
        let unit = record.unitLabel.flatMap { $0.isEmpty ? nil : $0 } ?? "this chapter"
        return "Your \(missing.item.deviceName) read \(unit) from this source. Install it to continue at page "
            + "\(record.position + 1), or find the same title on a source you have."
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("\(missing.sourceName) isn’t installed here")
                    .font(.title3.weight(.bold))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(body1)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(action: install) {
                    Text("Install \(missing.sourceName)")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .foregroundStyle(palette.onPrimary)
                        .background(palette.primary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
                Button(action: find) {
                    Text("Find on another source")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .foregroundStyle(palette.readableAccent(on: palette.background))
                        .background(
                            Color.secondary.opacity(0.14),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
                Button(action: notNow) {
                    Text("Not now")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.plain)
                Text(
                    "Shows and movies never stop here: they play from the add-ons you have, at the same position, "
                        + "with a note naming the one used."
                )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 20)
            .padding(.top, 24)
            .padding(.bottom, 20)
        }
        .themedBackground()
    }
}
