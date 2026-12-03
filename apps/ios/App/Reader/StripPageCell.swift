import Observation
import SwiftUI
import UIKit

/// A page (or a slice of a very tall page) in the long strip, drawn with UIKit rather than a
/// SwiftUI hosting configuration: hosted cells laid their SwiftUI out again on every frame of a
/// scroll (their safe area changes as they move under the Dynamic Island and the home
/// indicator), which on a phone cost a good part of each frame. The bitmap shown is made off
/// the main thread (`StripPageRender`): the border crop or slice band copied out, "Enhance" and
/// the colour filters applied, in the format Core Animation draws without converting. While a
/// page loads it shows its number and a spinner; when it fails, the error and Retry.
@MainActor
final class StripPageCell: UICollectionViewCell {
    private let imageView = UIImageView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let label = UILabel()
    private let icon = UIImageView(image: UIImage(systemName: "exclamationmark.triangle"))
    private let retry = UIButton(configuration: .filled())
    private let stack = UIStackView()

    private var entry: StripEntry?
    private weak var model: ReaderModel?
    private var displayScale: CGFloat = 3
    /// Bumped whenever the cell shows something else, so late renders and changes are ignored.
    private var generation = 0
    private var observation = 0
    private var render: Task<Void, Never>?
    /// The key of the bitmap shown, or being made.
    private var shownKey: String?
    /// How the image is placed: from the top at the image's shape, or shifted (a rotated slice).
    private var placement: (aspectRatio: CGFloat?, slice: StripSlice?) = (nil, nil)
    private var laidOutWidth: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.clipsToBounds = true
        imageView.contentMode = .scaleToFill
        imageView.accessibilityIgnoresInvertColors = true
        contentView.addSubview(imageView)
        spinner.color = .white
        label.textColor = .gray
        label.font = .preferredFont(forTextStyle: .caption1)
        label.numberOfLines = 0
        label.textAlignment = .center
        icon.tintColor = .white
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .largeTitle)
        retry.configuration?.title = "Retry"
        retry.addAction(UIAction { [weak self] _ in self?.retryTapped() }, for: .primaryActionTriggered)
        for view in [icon, spinner, label, retry] as [UIView] {
            stack.addArrangedSubview(view)
        }
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualTo: contentView.widthAnchor, constant: -32),
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        generation += 1
        render?.cancel()
        render = nil
        shownKey = nil
        imageView.image = nil
        entry = nil
    }

    /// Shows `entry`, following its page and the reader's settings until the cell is reused.
    func show(_ entry: StripEntry, model: ReaderModel, palette: Palette, displayScale: CGFloat) {
        if entry.id != self.entry?.id {
            generation += 1
            render?.cancel()
            render = nil
            shownKey = nil
            imageView.image = nil
        }
        self.entry = entry
        self.model = model
        self.displayScale = displayScale
        retry.configuration?.baseBackgroundColor = UIColor(palette.primary)
        observe()
    }

    /// Applies the page's state now and again whenever what it read changes.
    private func observe() {
        // Only the latest tracking follows on; earlier ones fire into nothing.
        observation += 1
        let token = observation
        withObservationTracking { [weak self] in
            self?.apply()
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, observation == token, entry != nil else { return }
                observe()
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        placeImage()
        // "Enhance" depends on the width shown.
        if bounds.width != laidOutWidth {
            laidOutWidth = bounds.width
            if entry != nil, bounds.width > 0 {
                observe()
            }
        }
    }

    private func apply() {
        guard let entry, let model, case let .page(page) = entry.item else { return }
        let first = entry.slice.map { $0.index == 0 } ?? true
        switch page.state {
        case .ready:
            stack.isHidden = true
            spinner.stopAnimating()
            showImage(of: page, model: model)
        case let .failed(message):
            imageView.image = nil
            shownKey = nil
            setStatus(visible: first, spinning: false, text: message, failed: true)
        case .queued, .loading:
            imageView.image = nil
            shownKey = nil
            setStatus(visible: first, spinning: true, text: "\(page.index + 1)", failed: false)
        }
    }

    private func setStatus(visible: Bool, spinning: Bool, text: String, failed: Bool) {
        stack.isHidden = !visible
        if spinning, visible {
            spinner.startAnimating()
        } else {
            spinner.stopAnimating()
        }
        spinner.isHidden = !spinning
        icon.isHidden = !failed
        retry.isHidden = !failed
        label.text = text
        label.textColor = failed ? .white : .gray
        label.font = .preferredFont(forTextStyle: failed ? .footnote : .caption1)
    }

    private func showImage(of page: ReaderPage, model: ReaderModel) {
        guard let entry, let request = StripPageRender.request(
            page: page,
            slice: entry.slice,
            model: model,
            pixelWidth: (bounds.width * displayScale).rounded()
        ) else {
            imageView.image = nil
            return
        }
        placement = (request.aspectRatio, request.shifted ? entry.slice : nil)
        guard request.key != shownKey else { return }
        shownKey = request.key
        render?.cancel()
        if let ready = request.ready {
            imageView.image = ready
            placeImage()
            return
        }
        // Until the bitmap is made: the page itself when only "Enhance" is pending, else nothing
        // (a crop or band would be copied out on the main thread, filters would flash).
        imageView.image = request.placeholder
        placeImage()
        let token = generation
        render = Task { [weak self] in
            guard let image = await StripPageRender.make(request), !Task.isCancelled,
                  let self, generation == token, shownKey == request.key else { return }
            imageView.image = image
            placeImage()
        }
    }

    private func placeImage() {
        let size = contentView.bounds.size
        if let slice = placement.slice {
            imageView.frame = CGRect(x: 0, y: -slice.band.lowerBound, width: size.width, height: slice.pageHeight)
        } else if entry?.slice != nil {
            imageView.frame = CGRect(origin: .zero, size: size)
        } else {
            imageView.frame = StripScrolling.imageFrame(aspectRatio: placement.aspectRatio, in: size)
        }
    }

    private func retryTapped() {
        guard let model, case let .page(page)? = entry?.item else { return }
        model.retry(page)
    }
}

/// The band of a page image a slice shows (`StripSlicing`).
enum StripBand {
    /// The band's rows of the image; nil for a rotated image or an empty band.
    static func rows(of image: UIImage, band: ClosedRange<CGFloat>, pageHeight: CGFloat) -> Range<Int>? {
        guard image.imageOrientation == .up, let cgImage = image.cgImage else { return nil }
        let rows = StripSlicing.pixelRows(of: band, pageHeight: pageHeight, pixelHeight: cgImage.height)
        return rows.isEmpty ? nil : rows
    }

    /// The band's rows of the image, as an image of their own; nil for a rotated image.
    static func crop(_ image: UIImage, band: ClosedRange<CGFloat>, pageHeight: CGFloat) -> UIImage? {
        guard let rows = rows(of: image, band: band, pageHeight: pageHeight), let cgImage = image.cgImage,
              let piece = cgImage.cropping(to: CGRect(
                  x: 0,
                  y: rows.lowerBound,
                  width: cgImage.width,
                  height: rows.count
              ))
        else { return nil }
        return UIImage(cgImage: piece, scale: image.scale, orientation: .up)
    }
}
