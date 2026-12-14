import MangaData
import SwiftUI
import YorinAccount

/// Above the read button: "Continue from page 23 · iPhone · 5 min ago" when the latest reading
/// position of this manga came from another device. Tapping opens the reader there (the
/// reader resumes at the chapter's saved page, which sync brought over).
struct ContinueFromDeviceBanner: View {
    let mangaID: Int64
    /// Changes whenever the chapters' read state or positions do, to look again.
    let reloadKey: Int

    @Environment(AppModel.self) private var app
    @Environment(\.navigate) private var navigate
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @State private var hint: ContinueHint?

    var body: some View {
        Group {
            if let hint {
                Button {
                    if let page = hint.resumePage {
                        app.continuity.setResumePage(page, chapterID: hint.chapterID)
                    }
                    navigate(.reader(mangaID: mangaID, chapterID: hint.chapterID))
                } label: {
                    label(hint)
                }
                .buttonStyle(PressableStyle())
                .padding(.horizontal, 24)
                .accessibilityHint("Opens the reader")
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .task(id: "\(reloadKey)-\(app.sync.lastSync?.timeIntervalSince1970 ?? 0)-\(app.continueOn.revision)") {
            let position = try? await app.database.latestReadingPosition(mangaID: mangaID)
            var fresh = ReadingPositionSync.hint(for: position, installID: app.sync.installID)
            // The newest of the folder sync's position and what an account device is reading now.
            if let live = await nowPlayingHint(), live.updatedAt > (fresh?.updatedAt ?? 0) {
                fresh = live
            }
            if fresh != hint {
                withAnimation(.snappy) { hint = fresh }
            }
        }
    }

    /// The account's now-playing record for this manga as a hint, when the chapter is here.
    private func nowPlayingHint() async -> ContinueHint? {
        guard let manga = try? await app.database.manga(id: mangaID),
              let record = await app.continueOn.hintRecord(
                  itemKey: CloudKeys.manga(source: manga.source, url: manga.url)
              ),
              record.kind == .manga, record.position > 0, record.unitKey.hasPrefix("ch:"),
              let chapter = try? await app.database.chapters(mangaID: mangaID)
              .first(where: { $0.url == String(record.unitKey.dropFirst(3)) }),
              let chapterID = chapter.id
        else { return nil }
        return ContinueHint(
            chapterID: chapterID,
            chapterName: record.unitLabel.flatMap { $0.isEmpty ? nil : $0 } ?? chapter.name,
            page: Int(record.position) + 1,
            deviceName: record.deviceName,
            updatedAt: record.at - app.account.clockOffset,
            resumePage: Int(record.position)
        )
    }

    private func label(_ hint: ContinueHint) -> some View {
        let card = palette.card(dark: colorScheme == .dark)
        return HStack(spacing: 10) {
            Image(systemName: "arrow.triangle.branch")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(palette.readableAccent(on: card))
            VStack(alignment: .leading, spacing: 1) {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    Text(hint.text(now: context.date))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.primary)
                        .adaptiveLineLimit(1)
                }
                Text(hint.chapterName)
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
                    .adaptiveLineLimit(1)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.35 : 0.1), radius: 8, y: 3)
        .accessibilityElement(children: .combine)
    }
}

extension [ChapterRecord] {
    /// Changes when any chapter's read state or saved page does.
    var positionKey: Int {
        var hasher = Hasher()
        for chapter in self {
            hasher.combine(chapter.id)
            hasher.combine(chapter.read)
            hasher.combine(chapter.lastPageRead)
        }
        return hasher.finalize()
    }
}
