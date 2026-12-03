import MangaData
import SwiftUI

/// "Share as image": the manga's card in each look, swiped through in a preview, in post or
/// story shape, then shared with the link or saved to Photos.
struct ShareCardSheet: View {
    let manga: MangaRecord
    let chapters: [ChapterRecord]
    let sourceName: String
    let url: URL?

    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @AppStorage("share_card_style") private var style: ShareCardStyle = .poster
    @AppStorage("share_card_format") private var format: ShareCardFormat = .post
    @AppStorage("share_card_description") private var showDescription = true
    @AppStorage("share_card_score") private var showScore = true
    @State private var cover: UIImage?
    @State private var score: ShareCardContent.Score?
    @State private var notice: ExportNotice?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: 18) {
                        carousel
                        StylePicker(selection: $style)
                        options
                    }
                    .padding(.vertical, 12)
                }
                actions
            }
            .themedBackground()
            .navigationTitle("Share as image")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
            .exportNotice($notice)
        }
        .task { await load() }
    }

    private var content: ShareCardContent {
        let language = app.catalog(id: manga.source)?.lang
        return ShareCardContent(
            manga: manga,
            chapters: chapters,
            sourceName: sourceName,
            language: language,
            score: score,
            cover: cover,
            url: url
        )
    }

    private func card(_ style: ShareCardStyle) -> ShareCardView {
        ShareCardView(
            content: content,
            style: style,
            format: format,
            accent: palette.primary,
            showDescription: showDescription,
            showScore: showScore
        )
    }

    /// The three looks side by side, swiped through; the one shown is the one shared.
    private var carousel: some View {
        let canvas = format.canvas
        let height: CGFloat = format == .story ? 440 : 380
        let scale = height / canvas.height
        return TabView(selection: $style) {
            ForEach(ShareCardStyle.allCases) { style in
                card(style)
                    .scaleEffect(scale)
                    .frame(width: canvas.width * scale, height: canvas.height * scale)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .shadow(color: .black.opacity(0.25), radius: 14, y: 8)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(style.title) card preview")
                    .accessibilityHint("Swipe left or right to change the look")
                    .tag(style)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .frame(height: height + 30)
        .motionAnimation(.snappy, value: format)
    }

    private var options: some View {
        VStack(spacing: 12) {
            Picker("Format", selection: $format) {
                ForEach(ShareCardFormat.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            VStack(spacing: 0) {
                Toggle("Description", isOn: $showDescription)
                    .disabled(manga.description?.isEmpty ?? true)
                Divider().padding(.vertical, 10)
                Toggle(score.map { "\($0.tracker) score" } ?? "Tracker score", isOn: $showScore)
                    .disabled(score == nil)
            }
            .font(.subheadline)
            .themedCard(padding: 14)
        }
        .padding(.horizontal, 20)
    }

    private var actions: some View {
        AdaptiveStack(spacing: 12) {
            Button {
                save()
            } label: {
                Label("Save", systemImage: "arrow.down.to.line").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            Button {
                share()
            } label: {
                Label("Share", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
        }
        .controlSize(.large)
        .fontWeight(.semibold)
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }

    // MARK: Work

    private func load() async {
        if let thumbnail = manga.coverURL {
            cover = try? await ImageLoader.shared.image(for: thumbnail, referer: app.referer(sourceID: manga.source))
        }
        if let id = manga.id {
            let tracks = await (try? app.database.tracks(mangaID: id)) ?? []
            score = ShareCardContent.score(tracks: tracks, tracking: app.tracking)
        }
    }

    private func render() -> UIImage? {
        let renderer = ImageRenderer(content: card(style))
        renderer.scale = ShareCardFormat.renderScale
        renderer.proposedSize = ProposedViewSize(format.canvas)
        return renderer.uiImage
    }

    private func share() {
        guard let image = render() else { return }
        ImageExport.share(image, name: ImageExport.fileName(manga.title, suffix: style.title), text: content.linkText)
    }

    private func save() {
        guard let image = render() else { return }
        Task {
            do {
                try await ImageExport.saveToPhotos(image)
                notice = .saved
            } catch {
                notice = .failed(error.localizedDescription)
            }
        }
    }
}

/// The three looks as captioned buttons under the preview.
private struct StylePicker: View {
    @Binding var selection: ShareCardStyle

    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        // A column when the captions don't fit side by side (large text sizes).
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { buttons }
            VStack(spacing: 8) { buttons }
        }
    }

    private var buttons: some View {
        ForEach(ShareCardStyle.allCases) { style in
            let selected = style == selection
            Button {
                Haptics.play(.selection)
                Motion.animate(.snappy) { selection = style }
            } label: {
                Text(style.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(selected ? palette.onPrimary : Color.primary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(
                        selected ? palette.primary : palette.card(dark: colorScheme == .dark),
                        in: Capsule()
                    )
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
    }
}

/// A short confirmation after saving or a reason it failed.
enum ExportNotice: Equatable {
    case saved
    case failed(String)

    var text: String {
        switch self {
        case .saved: "Saved to Photos"
        case let .failed(message): message
        }
    }

    var systemImage: String {
        switch self {
        case .saved: "checkmark.circle.fill"
        case .failed: "exclamationmark.triangle.fill"
        }
    }
}

extension View {
    /// Shows `notice` as a capsule at the top for a moment.
    func exportNotice(_ notice: Binding<ExportNotice?>) -> some View {
        overlay(alignment: .top) {
            if let current = notice.wrappedValue {
                Label(current.text, systemImage: current.systemImage)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(.black.opacity(0.78), in: Capsule())
                    .padding(.top, 8)
                    .toastTransition(edge: .top)
                    .task(id: current) {
                        Haptics.play(current == .saved ? .success : .failure)
                        AccessibilityNotification.Announcement(current.text).post()
                        try? await Task.sleep(for: .seconds(2))
                        notice.wrappedValue = nil
                    }
                    .allowsHitTesting(false)
            }
        }
        .motionAnimation(Motion.bouncy, value: notice.wrappedValue)
    }
}
