import CoreImage.CIFilterBuiltins
import SwiftUI

/// A crisp, white-backed QR code for `text`.
struct TVQRCode: View {
    let text: String

    var body: some View {
        if let image = Self.render(text) {
            Image(decorative: image, scale: 1)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
                .padding(20)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
    }

    private static func render(_ text: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        return CIContext().createCGImage(
            output.transformed(by: CGAffineTransform(scaleX: 12, y: 12)),
            from: output.extent
                .applying(CGAffineTransform(scaleX: 12, y: 12))
        )
    }
}
