import CoreImage
import SwiftUI

/// What a reader screenshot is labelled with.
struct ShotInfo: Equatable {
    var title: String
    var chapter: String
    var pages: String
    var source: String
    var coverURL: String?
    var referer: String?
    /// The series, for social actions on the capture (`SocialFeatures.captureAction`); nil
    /// outside the reader.
    var series: ShotSeries?

    /// "Page 5 of 40", "Pages 5–7 of 40" (1-based).
    static func pagesLabel(first: Int, last: Int, total: Int) -> String {
        let span = first == last ? "Page \(first)" : "Pages \(first)–\(last)"
        return total > 0 ? "\(span) of \(total)" : span
    }
}

/// How the label sits on a screenshot.
enum ShotLayout: String, CaseIterable, Identifiable {
    case footer, chip, none

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .footer: "Footer"
        case .chip: "Glass chip"
        case .none: "None"
        }
    }
}

struct StylisedShotRequest: Identifiable {
    let id = UUID()
    let image: UIImage
    let info: ShotInfo
}

/// Draws a screenshot with its label: the page pixels as they are (at most `maxWidth` wide),
/// a footer bar under them, or a frosted chip in the bottom corner over a blurred copy of the
/// page. The label is laid out for a 390 point width and scaled to the image.
@MainActor
enum ShotRenderer {
    static let maxWidth: CGFloat = 1440
    static let designWidth: CGFloat = 390

    static func render(
        _ image: UIImage,
        info: ShotInfo,
        cover: UIImage?,
        layout: ShotLayout,
        accent: Color
    ) -> UIImage {
        let pixelWidth = image.size.width * image.scale
        let pixelHeight = image.size.height * image.scale
        guard pixelWidth > 0, pixelHeight > 0 else { return image }
        let width = min(pixelWidth, maxWidth).rounded()
        let height = (pixelHeight * width / pixelWidth).rounded()
        let unit = width / designWidth
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        switch layout {
        case .none:
            guard width < pixelWidth else { return image }
            return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { _ in
                image.draw(in: CGRect(x: 0, y: 0, width: width, height: height))
            }
        case .footer:
            guard let footer = label(ShotFooter(info: info, cover: cover, accent: accent), unit: unit)
            else { return image }
            let footerHeight = (footer.size.height * unit).rounded()
            let size = CGSize(width: width, height: height + footerHeight)
            return UIGraphicsImageRenderer(size: size, format: format).image { _ in
                image.draw(in: CGRect(x: 0, y: 0, width: width, height: height))
                footer.draw(in: CGRect(x: 0, y: height, width: width, height: footerHeight))
            }
        case .chip:
            guard let chip = label(ShotChip(info: info, cover: cover, accent: accent), unit: unit) else { return image }
            let margin = 14 * unit
            let chipSize = CGSize(width: chip.size.width * unit, height: chip.size.height * unit)
            let frame = CGRect(
                x: margin,
                y: max(height - margin - chipSize.height, 0),
                width: chipSize.width,
                height: chipSize.height
            )
            let backdrop = blurredCrop(of: image, rect: frame, outputWidth: width, radius: 9 * unit)
            return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { _ in
                image.draw(in: CGRect(x: 0, y: 0, width: width, height: height))
                if let backdrop {
                    UIBezierPath(roundedRect: frame, cornerRadius: ShotChip.radius * unit).addClip()
                    backdrop.draw(in: frame)
                }
                chip.draw(in: frame)
            }
        }
    }

    /// The label view as an image: its size in points, `unit` pixels per point.
    private static func label(_ view: some View, unit: CGFloat) -> UIImage? {
        let renderer = ImageRenderer(content: view.environment(\.colorScheme, .dark))
        renderer.scale = unit
        return renderer.uiImage
    }

    /// The part of `image` under `rect` (in output pixels), blurred, for the chip's frosted glass.
    private static func blurredCrop(
        of image: UIImage,
        rect: CGRect,
        outputWidth: CGFloat,
        radius: CGFloat
    ) -> UIImage? {
        guard let cgImage = image.cgImage else { return nil }
        let scale = CGFloat(cgImage.width) / outputWidth
        let source = CGRect(
            x: rect.minX * scale,
            y: rect.minY * scale,
            width: rect.width * scale,
            height: rect.height * scale
        ).integral
        guard let crop = cgImage.cropping(to: source) else { return nil }
        let input = CIImage(cgImage: crop)
        let output = input.clampedToExtent().applyingGaussianBlur(sigma: radius * scale).cropped(to: input.extent)
        guard let blurred = CIContext().createCGImage(output, from: input.extent) else { return nil }
        return UIImage(cgImage: blurred)
    }
}

/// The footer bar: cover, title, chapter, pages and source, with the app's mark.
private struct ShotFooter: View {
    let info: ShotInfo
    let cover: UIImage?
    let accent: Color

    var body: some View {
        let tint = accent.contrastRatio(with: Color(white: 0.08)) >= 3 ? accent : .white
        HStack(spacing: 12) {
            ShotCover(image: cover, width: 34, tint: tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(info.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Text(info.chapter).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.72))
                    .lineLimit(1)
                Text([info.pages, info.source].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.5))
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(spacing: 4) {
                BrandGlyph(tint: tint, size: 22)
                Text(Brand.name).font(.system(size: 9, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.8))
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(width: ShotRenderer.designWidth)
        .background {
            LinearGradient(colors: [Color(white: 0.09), Color(white: 0.05)], startPoint: .top, endPoint: .bottom)
                .overlay(alignment: .top) {
                    LinearGradient(
                        colors: [.clear, tint.opacity(0.8), .clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(height: 1)
                }
        }
    }
}

/// The floating chip: a compact label on frosted glass in the bottom corner.
private struct ShotChip: View {
    static let radius: CGFloat = 14

    let info: ShotInfo
    let cover: UIImage?
    let accent: Color

    var body: some View {
        let tint = accent.contrastRatio(with: Color(white: 0.08)) >= 3 ? accent : .white
        HStack(spacing: 9) {
            ShotCover(image: cover, width: 24, tint: tint)
            VStack(alignment: .leading, spacing: 1) {
                Text(info.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Text([info.chapter, info.pages].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(1)
            }
            .frame(maxWidth: 210, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            Rectangle().fill(.white.opacity(0.2)).frame(width: 0.5, height: 26)
            BrandGlyph(tint: tint, size: 18)
        }
        .foregroundStyle(.white)
        .padding(.leading, 6)
        .padding(.trailing, 9)
        .padding(.vertical, 6)
        .background {
            RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
                .fill(.black.opacity(0.42))
                .overlay {
                    RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
                        .strokeBorder(.white.opacity(0.22), lineWidth: 0.6)
                }
        }
        .fixedSize()
    }
}

private struct ShotCover: View {
    let image: UIImage?
    let width: CGFloat
    let tint: Color

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                tint.opacity(0.6).overlay {
                    Image(systemName: "book.closed.fill").font(.system(size: width / 2.6)).foregroundStyle(.white)
                }
            }
        }
        .frame(width: width, height: width * 1.5)
        .clipShape(RoundedRectangle(cornerRadius: width / 7, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: width / 7, style: .continuous).strokeBorder(
                .white.opacity(0.15),
                lineWidth: 0.5
            )
        }
    }
}

/// The stylised screenshot's preview: the shot with its label, the label's layout, then
/// share or save.
struct StylisedShotSheet: View {
    let request: StylisedShotRequest

    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @AppStorage("reader_shot_layout") private var layout: ShotLayout = .footer
    @State private var cover: UIImage?
    @State private var rendered: UIImage?
    @State private var notice: ExportNotice?
    @State private var socialSheet: SocialSheet?

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                ScrollView {
                    Image(uiImage: rendered ?? request.image)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .shadow(color: .black.opacity(0.3), radius: 12, y: 6)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 12)
                }
                .scrollIndicators(.hidden)
                // Opens on the bottom, where the label is.
                .defaultScrollAnchor(.bottom)
                Picker("Label", selection: $layout) {
                    ForEach(ShotLayout.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 20)
                HStack(spacing: 12) {
                    Button { save() } label: {
                        Label("Save", systemImage: "arrow.down.to.line").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    Button { share() } label: {
                        Label("Share", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }
                .controlSize(.large)
                .fontWeight(.semibold)
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
                .disabled(rendered == nil)
            }
            .themedBackground()
            .navigationTitle("Screenshot")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                if let series = request.info.series, let social = Social.features,
                   let action = social.captureAction {
                    ToolbarItem(placement: .primaryAction) {
                        Button(action.title, systemImage: action.systemImage) {
                            socialSheet = social.captureSheet(image: request.image, series: series)
                        }
                    }
                }
            }
            .exportNotice($notice)
            .socialSheet($socialSheet)
        }
        .task(id: layout) {
            if cover == nil, let url = request.info.coverURL {
                cover = try? await ImageLoader.shared.image(for: url, referer: request.info.referer)
            }
            rendered = ShotRenderer.render(
                request.image,
                info: request.info,
                cover: cover,
                layout: layout,
                accent: palette.primary
            )
        }
    }

    private func share() {
        guard let rendered else { return }
        ImageExport.share(rendered, name: ImageExport.fileName(request.info.title, suffix: request.info.pages))
    }

    private func save() {
        guard let rendered else { return }
        Task {
            do {
                try await ImageExport.saveToPhotos(rendered)
                notice = .saved
            } catch {
                notice = .failed(error.localizedDescription)
            }
        }
    }
}
