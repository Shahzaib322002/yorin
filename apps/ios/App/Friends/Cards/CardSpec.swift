import CoreGraphics
import CoreText
import OSLog
import UIKit

/// Shiori Cards v1.2's fixed card geometry and metadata layout, in master pixels (1500 × 2100,
/// origin top-left). Mirrors the brief's §10 `CARD` constant so Android, iOS and the server use the
/// same numbers; every output scales them uniformly by `outputWidth / 1500`.
enum CardSpec {
    static let width: CGFloat = 1500
    static let height: CGFloat = 2100
    /// Width : height = 5 : 7 for every card, both faces.
    static let aspect: CGFloat = 5.0 / 7.0
    /// The digital preview's corner radius: 36 px at master size (2.4 % of the width).
    static let previewRadius: CGFloat = 36

    /// The print fraction (left empty for now: nil draws nothing).
    static let print = TextRegion(x: 75, y: 84, width: 315, height: 105, baseline: 161)
    /// The card number, "No. 0003".
    static let cardId = TextRegion(x: 75, y: 1953, width: 420, height: 84, baseline: 2012)
    /// Areas ornaments, overlays and lettering keep clear of.
    static let printExclusion = CGRect(x: 60, y: 63, width: 360, height: 147)
    static let cardIdExclusion = CGRect(x: 60, y: 1932, width: 465, height: 126)

    static let metadata = Metadata(fontSize: 42, minFontSize: 32, fill: "#F2EEE8")

    static var size: CGSize {
        CGSize(width: width, height: height)
    }

    struct TextRegion: Equatable {
        var x: CGFloat
        var y: CGFloat
        var width: CGFloat
        var height: CGFloat
        var baseline: CGFloat

        var rect: CGRect {
            CGRect(x: x, y: y, width: width, height: height)
        }

        /// The widest a line may be: the region's width minus 12 px.
        var maxLineWidth: CGFloat {
            width - 12
        }
    }

    struct Metadata: Equatable {
        var fontSize: CGFloat
        var minFontSize: CGFloat
        var fill: String
        /// A very subtle dark outline for contrast (≤ 1.5 px at master size).
        var strokeWidth: CGFloat = 1.2
        var strokeColor = "#000000"
        var strokeOpacity: CGFloat = 0.45
    }

    /// Master pixels → output for a card `outputWidth` wide.
    static func scale(forWidth outputWidth: CGFloat) -> CGFloat {
        outputWidth / width
    }

    /// The height a card `outputWidth` wide must have.
    static func height(forWidth outputWidth: CGFloat) -> CGFloat {
        outputWidth * 7 / 5
    }

    /// The preview corner radius for a card `outputWidth` wide.
    static func cornerRadius(width outputWidth: CGFloat) -> CGFloat {
        previewRadius * scale(forWidth: outputWidth)
    }

    /// "No. 0003": the serial padded to at least four digits, never cut ("No. 12345").
    static func cardNumber(_ serial: Int) -> String {
        "No. " + paddedSerial(serial)
    }

    /// "0003", "12345".
    static func paddedSerial(_ serial: Int) -> String {
        let digits = String(abs(serial))
        let padded = String(repeating: "0", count: max(0, 4 - digits.count)) + digits
        return serial < 0 ? "-" + padded : padded
    }

    /// Where an image that isn't 5:7 goes on the card: aspect-fit and centred, never stretched
    /// (legacy 1024 × 1536 AI cards → 1400 × 2100 with 50 px each side for the blurred backdrop).
    static func fitRect(_ image: CGSize, in canvas: CGSize) -> CGRect {
        guard image.width > 0, image.height > 0 else { return CGRect(origin: .zero, size: canvas) }
        let scale = min(canvas.width / image.width, canvas.height / image.height)
        let size = CGSize(width: image.width * scale, height: image.height * scale)
        return CGRect(
            x: (canvas.width - size.width) / 2,
            y: (canvas.height - size.height) / 2,
            width: size.width,
            height: size.height
        )
    }

    /// Whether an image already has the card's 5:7 shape (within half a percent).
    static func isCardShaped(_ image: CGSize) -> Bool {
        guard image.width > 0, image.height > 0 else { return false }
        return abs(image.width / image.height - aspect) / aspect < 0.005
    }
}

/// The one bundled metadata face (Inter Medium, SIL OFL 1.1, App/Friends/Cards/Fonts), with
/// tabular numerals; the same file ships in the Android app.
enum CardMetadataFont {
    static let postScriptName = "Inter-Medium"

    private static let tabularNumerals: [UIFontDescriptor.FeatureKey: Int] = [
        .type: kNumberSpacingType,
        .selector: kMonospacedNumbersSelector,
    ]

    static func font(size: CGFloat) -> UIFont {
        let base = UIFont(name: postScriptName, size: size)
            ?? UIFont.monospacedDigitSystemFont(ofSize: size, weight: .medium)
        let tabular = base.fontDescriptor.addingAttributes([
            .featureSettings: [tabularNumerals],
        ])
        return UIFont(descriptor: tabular, size: size)
    }

    /// Whether the bundled face is registered (Info.plist UIAppFonts).
    static var isBundledFontAvailable: Bool {
        UIFont(name: postScriptName, size: 12) != nil
    }

    static func width(_ text: String, size: CGFloat, kern: CGFloat = 0) -> CGFloat {
        NSAttributedString(string: text, attributes: [.font: font(size: size), .kern: kern]).size().width
    }
}
