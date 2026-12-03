import SwiftUI

/// Under the carousel, for the centred card: Flip, Save front/back, Print sheet, Share, favourite
/// and delete (own cards), the original panel and the details.
struct CardDetailPanel: View {
    let id: String
    /// The card's full images from the carousel (for exports and the original panel).
    let images: CardImages
    @Binding var flipped: Bool
    let deleted: () -> Void

    @Environment(\.palette) private var palette
    @State private var confirmDelete = false
    @State private var showingOriginal = false
    @State private var notice: ExportNotice?
    private var store: CardStore {
        .shared
    }

    var body: some View {
        Group {
            if let card = store.card(id) {
                content(card)
            } else {
                Color.clear
            }
        }
        .exportNotice($notice)
    }

    private func content(_ card: ShioriCard) -> some View {
        VStack(spacing: 14) {
            actions(card)
            originalButton(card)
            details(card)
        }
        .frame(maxWidth: .infinity)
        .sheet(isPresented: $showingOriginal) {
            if let art = images.art {
                CardOriginalPanel(art: art, title: card.cardName, serial: card.serialText)
            }
        }
        .confirmationDialog("Delete this card?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                Task {
                    if await store.delete(card) {
                        deleted()
                    }
                }
            }
        } message: {
            Text("It's gone for good, and it doesn't give back today's pull.")
        }
    }

    private func backFace(_ card: ShioriCard) -> CardBackFace {
        CardBackFace(card: card)
    }

    private func flip() {
        withAnimation(.spring(response: 0.5, dampingFraction: 0.8)) { flipped.toggle() }
        Haptics.play(.selection)
    }

    /// One row when everything fits at full size (others' cards); otherwise Flip, Save and Print
    /// on top and Share, Favourite and Delete, titled, below: every label stays readable.
    private func actions(_ card: ShioriCard) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                primaryActions(card)
                secondaryActions(card, titled: false)
            }
            VStack(spacing: 8) {
                HStack(spacing: 8) { primaryActions(card) }
                HStack(spacing: 8) { secondaryActions(card, titled: true) }
            }
        }
        .buttonStyle(.bordered)
        .font(.subheadline.weight(.semibold))
        .lineLimit(1)
        .padding(.horizontal, 16)
    }

    @ViewBuilder
    private func primaryActions(_ card: ShioriCard) -> some View {
        Button { flip() } label: {
            Label("Flip", systemImage: "arrow.trianglehead.2.clockwise.rotate.90").frame(maxWidth: .infinity)
        }
        Menu {
            Button { save(card, back: false) } label: { Label("Save front", systemImage: "photo") }
            Button { save(card, back: true) } label: { Label("Save back", systemImage: "list.bullet.rectangle") }
        } label: {
            Label("Save", systemImage: "arrow.down.to.line").frame(maxWidth: .infinity)
        }
        Button { printSheet(card) } label: {
            Label("Print", systemImage: "printer").frame(maxWidth: .infinity)
        }
    }

    /// Share, and for my own cards Favourite and Delete: icons in the single row; in the second,
    /// titled and as wide as their titles, so "Unfavourite" is never cut.
    private func secondaryActions(_ card: ShioriCard, titled: Bool) -> some View {
        Group {
            Button { share(card) } label: {
                Label("Share", systemImage: "square.and.arrow.up")
            }
            if card.owner == store.me {
                Button { Task { await store.toggleFavorite(card) } } label: {
                    Label(
                        card.favorite ? "Unfavourite" : "Favourite",
                        systemImage: card.favorite ? "heart.fill" : "heart"
                    )
                }
                Button(role: .destructive) { confirmDelete = true } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
        }
        .labelStyle(CardActionLabelStyle(titled: titled))
    }

    /// The player's screenshot the AI card was drawn from (AI cards redraw the scene).
    @ViewBuilder
    private func originalButton(_ card: ShioriCard) -> some View {
        if card.isCardEdit, images.art != nil {
            Button { showingOriginal = true } label: {
                Label("Original panel", systemImage: "photo").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 16)
        }
    }

    private func details(_ card: ShioriCard) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            row("Rank", card.grade.label)
            row("Theme", card.theme.name)
            row("Series", card.seriesTitle)
            if !card.chapterText.isEmpty {
                row("Chapter", card.chapterText)
            }
            if let source = card.sourceName {
                row("Source", source)
            }
            row("Pulled by", CardNames.name(card.owner))
            row("Pulled", card.createdAt.formatted(date: .abbreviated, time: .shortened))
            row("Serial", "\(card.serialText) · \(card.seasonText(zone: store.zone))")
            row("Stats", "POWER \(card.stats.power) · AURA \(card.stats.aura) · DRAMA \(card.stats.drama)")
            if let scores = card.scores {
                Divider()
                if let progress = CardRankProgress(scores: scores, grade: card.grade) {
                    CardRankProgressSection(progress: progress, grade: card.grade)
                    Divider()
                }
                Text("Judge's scores").font(.subheadline.weight(.bold))
                scoreBar("Memorable", scores.iconic)
                scoreBar("Emotion", scores.emotion)
                scoreBar("Composition", scores.composition)
                scoreBar("Impact", scores.action)
                scoreBar("Story", scores.story)
                scoreBar("Art quality", scores.artQuality)
            }
        }
        .themedCard(padding: 14, cornerRadius: 18)
        .padding(.horizontal, 16)
        .frame(maxWidth: 560)
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value).font(.subheadline.weight(.semibold)).multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func scoreBar(_ title: String, _ value: Double?) -> some View {
        if let value {
            HStack {
                Text(title).font(.caption).frame(width: 90, alignment: .leading)
                ProgressView(value: min(max(value, 0), 10), total: 10).tint(palette.primary)
                Text(String(format: "%.1f", value)).font(.caption.monospacedDigit()).frame(
                    width: 32,
                    alignment: .trailing
                )
            }
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: Export

    private func front(_ card: ShioriCard) -> UIImage? {
        guard let pack = CardPack.bundled else { return nil }
        let image = CardRenderer.render(
            CardFace(card: card, zone: store.zone),
            art: images.art,
            customFrame: images.customFrame,
            pack: pack
        )
        return image.pngData().flatMap(UIImage.init(data:))
    }

    private func back(_ card: ShioriCard) -> UIImage? {
        CardBackRenderer.png(backFace(card)).flatMap(UIImage.init(data:))
    }

    private func share(_ card: ShioriCard) {
        guard let png = front(card) else { return }
        ImageExport.share(png, name: ImageExport.fileName(card.cardName, suffix: card.serialText))
    }

    private func save(_ card: ShioriCard, back side: Bool) {
        guard let png = side ? back(card) : front(card) else { return }
        Task {
            do {
                try await ImageExport.saveToPhotos(png)
                notice = .saved
            } catch {
                notice = .failed(error.localizedDescription)
            }
        }
    }

    /// Front and back side by side at 63 × 88 mm with crop marks, as a PDF to print or share.
    private func printSheet(_ card: ShioriCard) {
        guard let front = front(card), let back = back(card) else { return }
        let caption = CardPrintSheet.caption(name: card.cardName, serial: card.serialText)
        let data = CardPrintSheet.pdf(front: front, back: back, caption: caption)
        do {
            let name = ImageExport.fileName(card.cardName, suffix: "\(card.serialText) print sheet")
            try ImageExport.present(items: [CardPrintSheet.temporaryFile(data, name: name)])
        } catch {
            notice = .failed(error.localizedDescription)
        }
    }
}

/// The original panel full screen, pinch to zoom, with Share.
private struct CardOriginalPanel: View {
    let art: CGImage
    let title: String
    let serial: String

    @Environment(\.dismiss) private var dismiss
    @State private var zoom: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1

    var body: some View {
        NavigationStack {
            Image(decorative: art, scale: 1)
                .resizable()
                .scaledToFit()
                .scaleEffect(min(max(zoom * pinch, 1), 5))
                .gesture(
                    MagnifyGesture()
                        .updating($pinch) { value, state, _ in state = value.magnification }
                        .onEnded { value in zoom = min(max(zoom * value.magnification, 1), 5) }
                )
                .onTapGesture(count: 2) { withAnimation { zoom = zoom > 1 ? 1 : 2.5 } }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black)
                .navigationTitle("Original panel")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { dismiss() }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button { share() } label: { Image(systemName: "square.and.arrow.up") }
                            .accessibilityLabel("Share")
                    }
                }
        }
    }

    private func share() {
        ImageExport.share(UIImage(cgImage: art), name: ImageExport.fileName(title, suffix: "\(serial) original"))
    }
}

/// Title and icon, or the icon alone (VoiceOver still reads the title).
private struct CardActionLabelStyle: LabelStyle {
    let titled: Bool

    func makeBody(configuration: Configuration) -> some View {
        if titled {
            TitleAndIconLabelStyle().makeBody(configuration: configuration)
        } else {
            IconOnlyLabelStyle().makeBody(configuration: configuration)
        }
    }
}
