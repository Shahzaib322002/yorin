import CoreText
import MangaData
import NovelCore
import SwiftUI
import UIKit

/// A book cover (2:3). Web novels load `coverURL`; imported books read the cover saved at import (or pull it from the
/// EPUB again). With no cover the title is set in the book serif on a tinted tile.
struct NovelCoverView: View {
    let title: String
    let coverURL: String?
    var sourceID: Int64 = 0
    var fileHash: String?
    var referer: String?
    var cornerRadius: CGFloat = 8
    /// A card of a source set to "Catalog first" asks for its catalog cover.
    var lookup: NovelCoverLookup?
    /// The title page's catalog cover: used when the plugin's is missing or fails to load.
    var fallbackURL: String?

    @Environment(AppModel.self) private var app
    @State private var local: UIImage?
    @State private var ownFailed = false
    @State private var ownLoaded = false
    /// The plugin's cover had not loaded after 3 s and a catalog cover exists: the catalog's stays (per novel).
    @State private var slow = false
    @State private var catalogFailed: Set<String> = []
    private var covers = NovelCatalogCovers.shared

    init(novel: NovelRecord, cornerRadius: CGFloat = 8, fallbackURL: String? = nil) {
        title = novel.title
        coverURL = novel.coverURL
        sourceID = novel.sourceID
        fileHash = novel.fileSHA256 ?? NovelFiles.hash(inURL: novel.url)
        self.cornerRadius = cornerRadius
        self.fallbackURL = fallbackURL
        lookup = NovelCoverLookup(
            sourceID: novel.sourceID,
            url: novel.url,
            title: novel.title,
            author: novel.author,
            kind: novel.kind
        )
    }

    init(
        title: String,
        coverURL: String?,
        referer: String? = nil,
        cornerRadius: CGFloat = 8,
        lookup: NovelCoverLookup? = nil
    ) {
        self.title = title
        self.coverURL = coverURL
        self.referer = referer
        self.cornerRadius = cornerRadius
        self.lookup = lookup
    }

    /// Which cover shows (`NovelCoverPick`, pinned by `cover-cases.json`): the plugin's, the catalog's or the
    /// generated one.
    private var shown: (pick: NovelCoverPick.Shown, catalog: String?) {
        var own: NovelCoverPick.Entry = coverURL == nil ? .missing : (ownFailed ? .failed : .ok)
        let first = lookup.map { covers.isCatalogFirst($0.sourceID) } ?? false
        var state: (catalog: NovelCoverPick.Catalog, cover: String?) = (.none, nil)
        if first, let lookup {
            state = covers.state(lookup)
        } else if let fallbackURL {
            state = (.match, fallbackURL)
        }
        if let cover = state.cover, catalogFailed.contains(cover) {
            state = (.matchFailed, nil)
        }
        if slow, own == .ok, state.catalog == .match {
            own = .failed
        }
        return (NovelCoverPick.pick(first ? .catalog : .source, entry: own, catalog: state.catalog), state.cover)
    }

    var body: some View {
        let shown = shown
        Color.novelsAccent.opacity(0.16)
            .aspectRatio(2 / 3, contentMode: .fit)
            .overlay {
                if let local {
                    Image(uiImage: local).resizable().scaledToFill()
                } else if shown.pick == .catalog, let cover = shown.catalog {
                    CoverImage(url: cover, cornerRadius: 0, guarded: true) { catalogFailed.insert(cover) }
                } else if shown.pick == .entry, let coverURL {
                    CoverImage(
                        url: coverURL,
                        referer: referer,
                        cornerRadius: 0,
                        guarded: true,
                        onFailure: { ownFailed = true },
                        onSuccess: { ownLoaded = true }
                    )
                } else {
                    fallback
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(.primary.opacity(0.08), lineWidth: 0.5))
            .task(id: fileHash) {
                guard let fileHash else { return }
                local = await NovelLocalCover.image(hash: fileHash)
            }
            .onAppear {
                if let lookup {
                    covers.visible(lookup, app: app)
                }
            }
            .onChange(of: coverURL) {
                ownFailed = false
                ownLoaded = false
                slow = false
            }
            .task(id: coverURL) {
                guard coverURL != nil, fallbackURL != nil || lookup != nil else { return }
                try? await Task.sleep(for: .seconds(3))
                if !Task.isCancelled, !ownLoaded {
                    slow = true
                }
            }
            .accessibilityHidden(true)
    }

    /// The title in Newsreader on a gradient from the title's hash (as the desktop's generated covers).
    private var fallback: some View {
        let hue = Double(NovelCoverStyle.hue(title))
        return ZStack {
            LinearGradient(
                colors: [
                    Color(hue: hue / 360, saturation: 0.36, brightness: 0.42),
                    Color(
                        hue: (hue + 35).truncatingRemainder(dividingBy: 360) / 360,
                        saturation: 0.42,
                        brightness: 0.2
                    ),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Text(NovelCoverStyle.title(title))
                .font(NovelSerif.font(size: 15))
                .multilineTextAlignment(.center)
                .foregroundStyle(Color.white.opacity(0.92))
                .lineLimit(6)
                .minimumScaleFactor(0.5)
                .padding(10)
        }
    }
}

/// The bundled Newsreader (variable weight), registered for SwiftUI the first time a cover needs it.
enum NovelSerif {
    private static let registered: Bool = {
        guard let url = Bundle.main.url(forResource: "Newsreader", withExtension: "ttf", subdirectory: "fonts")
            ?? Bundle.main.url(forResource: "Newsreader", withExtension: "ttf")
        else { return false }
        return CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }()

    static func font(size: CGFloat) -> Font {
        if registered, UIFont(name: "Newsreader", size: size) != nil {
            return .custom("Newsreader", size: size, relativeTo: .footnote).weight(.medium)
        }
        return .system(size: size, weight: .semibold, design: .serif)
    }
}

/// Covers of imported books, saved next to the book at import; rebuilt from the EPUB when the file is missing.
enum NovelLocalCover {
    private nonisolated(unsafe) static let cache = NSCache<NSString, UIImage>()

    static func image(hash: String) async -> UIImage? {
        if let cached = cache.object(forKey: hash as NSString) {
            return cached
        }
        let image = await Task.detached(priority: .utility) { () -> UIImage? in
            let file = NovelFiles.coverFile(sha256: hash)
            if let data = try? Data(contentsOf: file), let image = UIImage(data: data) {
                return image
            }
            let book = NovelFiles.root.appendingPathComponent(NovelFiles.relativeBookPath(sha256: hash))
            guard let data = (try? EpubBook(fileURL: book))?.coverData(), let image = UIImage(data: data) else {
                return nil
            }
            try? FileManager.default.createDirectory(at: NovelFiles.covers, withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
            return image
        }.value
        if let image {
            cache.setObject(image, forKey: hash as NSString)
        }
        return image
    }
}

/// A thin reading-progress bar.
struct NovelProgressBar: View {
    let value: Double
    var height: CGFloat = 4
    /// The track's colour; the reader passes its theme's text colour, so the line shows on Night and Sepia too.
    var track: Color = .primary.opacity(0.12)

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Capsule().fill(Color.novelsAccent)
                    .frame(width: max(0, min(1, value)) * proxy.size.width)
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// Status codes as manga's (`SManga`).
enum NovelStatusLabel {
    static func text(_ status: Int) -> String? {
        switch status {
        case 1: "Ongoing"
        case 2: "Completed"
        case 3: "Licensed"
        case 4: "Publishing finished"
        case 5: "Cancelled"
        case 6: "On hiatus"
        default: nil
        }
    }

    /// A plugin's status words (`Ongoing`, `Completed`, `On Hiatus`, …).
    static func code(_ text: String?) -> Int? {
        switch text?.lowercased() {
        case "ongoing": 1
        case "completed": 2
        case "licensed": 3
        case "cancelled", "canceled": 5
        case "on hiatus", "hiatus": 6
        case "unknown": 0
        default: nil
        }
    }
}

extension NovelKind {
    var label: String {
        switch self {
        case .web: "Web novel"
        case .light: "Light novel"
        case .book: "Book"
        }
    }
}

/// A failure with Retry, and "Open in web view" when a browser check is the cause.
struct NovelErrorView: View {
    let failure: NovelFailure
    var title = "Couldn't load"
    let retry: () -> Void
    var openWebView: ((URL) -> Void)?

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: "exclamationmark.triangle")
        } description: {
            Text(failure.message)
        } actions: {
            Button("Retry", action: retry)
                .buttonStyle(.borderedProminent)
                .frame(minHeight: 44)
            if let url = failure.challenge, let openWebView {
                Button("Open in web view") { openWebView(url) }
                    .buttonStyle(.bordered)
                    .frame(minHeight: 44)
            }
        }
    }
}

/// Placeholder covers while a list loads.
struct NovelSkeletonGrid: View {
    var count = 9
    /// Browse uses the manga source grid's 10 pt margin; the Library grid keeps the page margin.
    var browse = false

    var body: some View {
        LazyVGrid(columns: browse ? NovelGrid.browseColumns : NovelGrid.columns, spacing: browse ? 12 : 16) {
            ForEach(0 ..< count, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 6) {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(.primary.opacity(0.08))
                        .aspectRatio(2 / 3, contentMode: .fit)
                    RoundedRectangle(cornerRadius: 4).fill(.primary.opacity(0.08)).frame(height: 10)
                    RoundedRectangle(cornerRadius: 4).fill(.primary.opacity(0.08)).frame(width: 60, height: 10)
                }
            }
        }
        .padding(.horizontal, browse ? 10 : 16)
        .redacted(reason: .placeholder)
        .accessibilityElement()
        .accessibilityLabel("Loading")
    }
}

enum NovelGrid {
    static let columns = [GridItem(.adaptive(minimum: 104, maximum: 180), spacing: 12, alignment: .top)]
    /// Browse grids: the manga source grid's columns, spacing and side margin (`BrowseSourceView`).
    @MainActor static var browseColumns: [GridItem] {
        gridColumns(size: 1)
    }
}

/// A chip that filters a list.
struct NovelChip: View {
    let title: String
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(
                    isOn ? Color.novelsAccent : Color.primary.opacity(0.08),
                    in: Capsule()
                )
                .foregroundStyle(isOn ? Color.novelsOnAccent : Color.primary)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
    }
}
