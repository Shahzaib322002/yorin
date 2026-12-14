#if DEBUG
    import UIKit

    /// Synthetic pictures for the debug seed: a poster, a backdrop and a still per made-up title, drawn once into
    /// Caches and served as file URLs. No real artwork or names.
    enum TVSeedArt {
        enum Kind: String {
            case poster, backdrop, still

            var size: CGSize {
                switch self {
                case .poster: CGSize(width: 600, height: 900)
                case .backdrop: CGSize(width: 1920, height: 1080)
                case .still: CGSize(width: 768, height: 432)
                }
            }
        }

        static let directory: URL = {
            let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            let folder = base.appendingPathComponent("Yorin/seed", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return folder
        }()

        /// The file URL string of the picture, drawn on first use.
        static func url(_ kind: Kind, _ title: String, variant: Int = 0) -> String {
            let name = title.lowercased().filter { $0.isLetter || $0.isNumber }
            let file = directory.appendingPathComponent("\(kind.rawValue)-\(name)-\(variant).jpg")
            if !FileManager.default.fileExists(atPath: file.path) {
                let image = draw(kind, title, variant: variant)
                try? image.jpegData(compressionQuality: 0.82)?.write(to: file)
            }
            return file.absoluteString
        }

        private struct Seeded: RandomNumberGenerator {
            var state: UInt64
            mutating func next() -> UInt64 {
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return state
            }
        }

        private static func hash(_ text: String) -> UInt64 {
            text.unicodeScalars.reduce(5381) { ($0 &* 33) &+ UInt64($1.value) }
        }

        private static func draw(_ kind: Kind, _ title: String, variant: Int) -> UIImage {
            let size = kind.size
            let seed = hash(title) &+ UInt64(variant) &* 7919
            var rng = Seeded(state: seed)
            let hue = CGFloat(seed % 360) / 360
            let top = UIColor(hue: hue, saturation: 0.62, brightness: 0.62, alpha: 1)
            let bottom = UIColor(
                hue: (hue + 0.09).truncatingRemainder(dividingBy: 1),
                saturation: 0.75,
                brightness: 0.16,
                alpha: 1
            )
            let renderer = UIGraphicsImageRenderer(size: size)
            return renderer.image { context in
                let cg = context.cgContext
                let colors = [top.cgColor, bottom.cgColor] as CFArray
                if let gradient = CGGradient(
                    colorsSpace: CGColorSpaceCreateDeviceRGB(),
                    colors: colors,
                    locations: [0, 1]
                ) {
                    cg.drawLinearGradient(
                        gradient,
                        start: .zero,
                        end: CGPoint(x: size.width * 0.3, y: size.height),
                        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
                    )
                }
                // Stars.
                UIColor.white.withAlphaComponent(0.55).setFill()
                for _ in 0 ..< 36 {
                    let x = CGFloat.random(in: 0 ... size.width, using: &rng)
                    let y = CGFloat.random(in: 0 ... size.height * 0.5, using: &rng)
                    let r = CGFloat.random(in: 1 ... max(2, size.width / 500), using: &rng)
                    cg.fillEllipse(in: CGRect(x: x, y: y, width: r, height: r))
                }
                // The moon.
                let radius = size.width * (kind == .poster ? 0.2 : 0.09)
                let moon = CGPoint(
                    x: size.width * CGFloat.random(in: 0.55 ... 0.78, using: &rng),
                    y: size.height * (kind == .poster ? 0.28 : 0.3)
                )
                UIColor(hue: hue, saturation: 0.12, brightness: 1, alpha: 0.95).setFill()
                cg.fillEllipse(in: CGRect(
                    x: moon.x - radius,
                    y: moon.y - radius,
                    width: radius * 2,
                    height: radius * 2
                ))
                UIColor(hue: hue, saturation: 0.1, brightness: 1, alpha: 0.14).setFill()
                let halo = radius * 1.9
                cg.fillEllipse(in: CGRect(x: moon.x - halo, y: moon.y - halo, width: halo * 2, height: halo * 2))
                // Hills, back to front.
                for layer in 0 ..< 3 {
                    let base = size.height * (0.58 + CGFloat(layer) * 0.12)
                    let path = UIBezierPath()
                    path.move(to: CGPoint(x: 0, y: size.height))
                    path.addLine(to: CGPoint(x: 0, y: base))
                    var x: CGFloat = 0
                    while x < size.width {
                        let next = x + size.width / 3
                        let lift = CGFloat.random(in: -size.height * 0.1 ... size.height * 0.05, using: &rng)
                        path.addQuadCurve(
                            to: CGPoint(x: next, y: base + lift),
                            controlPoint: CGPoint(x: x + size.width / 6, y: base + lift - size.height * 0.1)
                        )
                        x = next
                    }
                    path.addLine(to: CGPoint(x: size.width, y: size.height))
                    path.close()
                    UIColor(hue: hue, saturation: 0.7, brightness: 0.28 - CGFloat(layer) * 0.07, alpha: 0.9).setFill()
                    path.fill()
                }
                if kind == .poster {
                    let style = NSMutableParagraphStyle()
                    style.alignment = .center
                    let shadow = NSShadow()
                    shadow.shadowColor = UIColor.black.withAlphaComponent(0.6)
                    shadow.shadowBlurRadius = 10
                    let attributes: [NSAttributedString.Key: Any] = [
                        .font: UIFont(name: "Georgia-Bold", size: 66) ?? UIFont.boldSystemFont(ofSize: 66),
                        .foregroundColor: UIColor.white,
                        .paragraphStyle: style,
                        .shadow: shadow,
                    ]
                    (title as NSString).draw(
                        in: CGRect(x: 40, y: size.height * 0.64, width: size.width - 80, height: size.height * 0.32),
                        withAttributes: attributes
                    )
                }
            }
        }
    }
#endif
