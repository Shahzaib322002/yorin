import SwiftUI

/// A source's icon, or its initial on a tinted square.
struct MediaSourceIcon: View {
    let url: URL?
    let name: String

    @State private var image: UIImage?

    var body: some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(.pink.gradient)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Text(String(name.prefix(1))).font(.headline).foregroundStyle(.white)
                }
            }
            .frame(width: 32, height: 32)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .task(id: url) { image = await MediaImages.load(url?.absoluteString) }
            .accessibilityHidden(true)
    }
}
