import SwiftUI

/// An image from the poster pipeline: decoded at `width × height` pixels, fading in when it arrives. Not
/// `AsyncImage`: rows scroll many of these, and the pipeline decodes small, off the main actor and cancels on
/// disappear.
struct TVRemoteImage: View {
    let url: String?
    let width: CGFloat
    let height: CGFloat
    var fit = false
    var referer: String?
    var placeholder: Color = TVTheme.surface

    @Environment(\.displayScale) private var displayScale
    @State private var image: CGImage?
    @State private var loadedURL: String?

    private var maxPixel: Int {
        Int((max(width, height) * max(displayScale, 1) * 1.1).rounded(.up))
    }

    var body: some View {
        ZStack {
            placeholder
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: fit ? .fit : .fill)
                    .frame(width: width, height: height)
                    .clipped()
                    .transition(.opacity)
            }
        }
        .frame(width: width, height: height)
        .clipped()
        .task(id: url) { await load() }
    }

    private func load() async {
        guard let url, !url.isEmpty else {
            image = nil
            return
        }
        if loadedURL == url, image != nil {
            return
        }
        if let hit = TVImagePipeline.cached(url, maxPixel: maxPixel) {
            image = hit
            loadedURL = url
            return
        }
        image = nil
        let result = await TVImagePipeline.shared.image(url, maxPixel: maxPixel, referer: referer)
        guard !Task.isCancelled, let result else { return }
        withAnimation(.easeOut(duration: 0.25)) {
            image = result
            loadedURL = url
        }
    }
}

/// A full-bleed backdrop (not sized per card): fills the proposed space.
struct TVBackdrop: View {
    let url: String?
    var referer: String?
    @State private var image: CGImage?

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                TVTheme.surface
                if let image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                        .transition(.opacity)
                }
            }
            .task(id: url) {
                guard let url, !url.isEmpty else {
                    image = nil
                    return
                }
                let pixel = 1920
                if let hit = TVImagePipeline.cached(url, maxPixel: pixel) {
                    image = hit
                    return
                }
                let result = await TVImagePipeline.shared.image(url, maxPixel: pixel, referer: referer)
                guard !Task.isCancelled, let result else { return }
                withAnimation(.easeOut(duration: 0.4)) { image = result }
            }
        }
    }
}
