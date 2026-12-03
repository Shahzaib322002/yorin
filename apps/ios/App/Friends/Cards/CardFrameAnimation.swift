import ImageIO
import SwiftUI
import UIKit

/// An animated card edit's decoded GIF: its frames and how long each shows. A class so views
/// can compare it by identity.
final class CardFrameAnimation: Sendable {
    let frames: [CGImage]
    let delays: [Double]
    let duration: Double

    init?(frames: [CGImage], delays: [Double]) {
        guard !frames.isEmpty, frames.count == delays.count else { return nil }
        self.frames = frames
        self.delays = delays
        duration = delays.reduce(0, +)
    }

    /// The GIF's frames with their delays (browsers' rule: under 20 ms reads as 100 ms); nil when
    /// it isn't a decodable image.
    static func decode(_ data: Data) -> CardFrameAnimation? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let count = CGImageSourceGetCount(source)
        var frames: [CGImage] = []
        var delays: [Double] = []
        for index in 0 ..< count {
            guard let image = CGImageSourceCreateImageAtIndex(source, index, nil) else { continue }
            frames.append(image)
            delays.append(delay(source, index))
        }
        return CardFrameAnimation(frames: frames, delays: delays)
    }

    private static func delay(_ source: CGImageSource, _ index: Int) -> Double {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        let value = (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
            ?? (gif?[kCGImagePropertyGIFDelayTime] as? Double) ?? 0.1
        return value < 0.02 ? 0.1 : value
    }

    /// The frame showing `time` seconds into the loop.
    func frame(at time: Double) -> CGImage {
        guard duration > 0, frames.count > 1 else { return frames[0] }
        var rest = time.truncatingRemainder(dividingBy: duration)
        if rest < 0 {
            rest += duration
        }
        for (index, delay) in delays.enumerated() {
            if rest < delay {
                return frames[index]
            }
            rest -= delay
        }
        return frames[frames.count - 1]
    }
}

/// The GIF frame for the moment as the whole card, placed like the still (`editRect`, aspect-fit
/// over the backdrop; the card view clips the corners).
struct CardFrameAnimationView: View {
    let animation: CardFrameAnimation
    let size: CGSize
    let time: Double

    var body: some View {
        let frame = animation.frame(at: time)
        let rect = CardGeometry.editRect(CGSize(width: frame.width, height: frame.height), canvas: size)
        Image(decorative: frame, scale: 1)
            .resizable()
            .interpolation(.high)
            .frame(width: rect.width, height: rect.height)
            .offset(x: rect.minX, y: rect.minY)
    }
}
