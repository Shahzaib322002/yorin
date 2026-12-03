import CoreGraphics
import Foundation
import os

/// The rendered card the owner uploads for Discord (backend/README.md v7 "Rendered cards"): the
/// export render (holo at the export tilt, transparent rounded corners) at 1080 × 1512.
enum CardRenderExport {
    static let width: CGFloat = 1080
    /// Above this the render is drawn smaller (the bucket allows 4 MB).
    static let maxBytes = 2_500_000

    static func png(_ face: CardFace, art: CGImage?, customFrame: CGImage?, pack: CardPack) -> Data? {
        let base = width / pack.manifest.canvas.width
        for factor in [1.0, 0.85, 0.7] {
            let image = CardRenderer.render(face, art: art, customFrame: customFrame, pack: pack, scale: base * factor)
            if let data = image.pngData(), data.count <= maxBytes {
                return data
            }
        }
        return nil
    }
}

extension CardStore {
    /// Whether the owner's render predates the card's custom frame (or is missing although the
    /// frame is ready): the album catch-up re-renders those.
    nonisolated static func renderIsStale(_ card: ShioriCard) -> Bool {
        guard card.frameStatus == .ready else { return false }
        guard card.renderPath != nil, let rendered = card.renderUpdatedAt else { return true }
        guard let ready = card.frameReadyAt else { return false }
        return rendered < ready
    }

    /// Renders one of my cards and uploads it (after the reveal, when its frame is ready, and in
    /// the album catch-up). Best effort: a failure is logged and tried again by the next trigger.
    /// Returns whether a render was uploaded.
    @discardableResult
    func uploadRender(_ card: ShioriCard, pack: CardPack? = CardPack.bundled) async -> Bool {
        guard let service, let me, card.owner == me, let pack else { return false }
        let key = "\(card.id)|\(card.frameImagePath ?? "-")"
        guard !renderUploads.contains(key) else { return false }
        renderUploads.insert(key)
        let loaded = await images(for: card)
        // Without the art (or a ready frame that didn't download) the render would be wrong.
        guard loaded.art != nil, card.frameImagePath == nil || loaded.customFrame != nil else {
            renderUploads.remove(key)
            return false
        }
        let face = CardFace(card: card, zone: zone)
        let (art, frame) = (loaded.art, loaded.customFrame)
        let png = await Task.detached(priority: .utility) {
            CardRenderExport.png(face, art: art, customFrame: frame, pack: pack)
        }.value
        guard let png else {
            renderUploads.remove(key)
            return false
        }
        // The frame got ready while this pack-frame render was drawn: the framed one wins.
        if card.frameImagePath == nil, self.card(card.id)?.frameImagePath != nil {
            return false
        }
        do {
            let path = try await service.uploadCardRender(cardID: card.id, png: png)
            noteRender(path, at: Date(), cardID: card.id)
            return true
        } catch {
            renderUploads.remove(key)
            Logger(subsystem: "Tachiyomi", category: "cards")
                .error("Card render upload failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// My cards whose render is older than their frame, one after another.
    func catchUpRenders() {
        let stale = mine.map(withNotedRender).filter(Self.renderIsStale)
        guard !stale.isEmpty else { return }
        Task { [weak self] in
            for card in stale {
                await self?.uploadRender(card)
            }
        }
    }
}
