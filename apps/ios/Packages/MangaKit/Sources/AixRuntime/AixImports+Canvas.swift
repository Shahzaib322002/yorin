import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import WasmKit

/// An image behind a descriptor: downloaded bytes, or what a canvas drew. Bytes are only decoded
/// when drawn or measured: a source may be handed bytes it still has to decrypt.
final class HostImage {
    private let data: Data?
    private var decoded: CGImage?
    private var triedDecoding = false

    init(data: Data) {
        self.data = data
    }

    /// Nil when `data` is not an image ImageIO can read.
    convenience init?(validating data: Data) {
        self.init(data: data)
        guard image != nil else { return nil }
    }

    init(image: CGImage) {
        data = nil
        decoded = image
        triedDecoding = true
    }

    var image: CGImage? {
        if !triedDecoding, let data {
            triedDecoding = true
            decoded = CGImageSourceCreateWithData(data as CFData, nil)
                .flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
        }
        return decoded
    }

    var width: Int {
        image?.width ?? 0
    }

    var height: Int {
        image?.height ?? 0
    }

    /// The original bytes, or a PNG of what was drawn.
    var encoded: Data? {
        if let data {
            return data
        }
        guard let decoded else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, decoded, nil)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }
}

/// A bitmap a source draws into, with a top-left origin like the canvas API expects.
final class HostCanvas {
    let context: CGContext
    let size: CGSize
    /// The transform from `set_transform`, applied to every draw call.
    var transform = CGAffineTransform.identity

    init?(width: Float, height: Float) {
        let width = Int(width.rounded(.up))
        let height = Int(height.rounded(.up))
        guard width > 0, height > 0, width * height <= 64_000_000,
              let context = CGContext(
                  data: nil,
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        self.context = context
        size = CGSize(width: width, height: height)
        // Flip once, so (0, 0) is the top left.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
    }

    /// Draws `image` into `rect`, upright in the flipped space.
    func draw(_ image: CGImage, in rect: CGRect) {
        context.saveGState()
        context.concatenate(transform)
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: rect.size))
        context.restoreGState()
    }

    func fill(_ path: CGPath, color: CGColor) {
        context.saveGState()
        context.concatenate(transform)
        context.addPath(path)
        context.setFillColor(color)
        context.fillPath()
        context.restoreGState()
    }

    func stroke(_ path: CGPath, style: StrokeStyle) {
        context.saveGState()
        context.concatenate(transform)
        context.addPath(path)
        context.setStrokeColor(style.color)
        context.setLineWidth(style.width)
        context.setLineCap(style.cap)
        context.setLineJoin(style.join)
        context.setMiterLimit(style.miterLimit)
        if !style.dashes.isEmpty {
            context.setLineDash(phase: style.dashPhase, lengths: style.dashes)
        }
        context.strokePath()
        context.restoreGState()
    }

    struct StrokeStyle {
        var color: CGColor
        var width: CGFloat
        var cap: CGLineCap
        var join: CGLineJoin
        var miterLimit: CGFloat
        var dashes: [CGFloat]
        var dashPhase: CGFloat
    }
}

/// A font descriptor. Text drawing is not implemented, so it only has to exist.
final class HostFont {}

/// `canvas` result codes (`CanvasError` in aidoku-rs).
private enum CanvasCode {
    static let invalidContext: Int32 = -1
    static let invalidImagePointer: Int32 = -2
    static let invalidImage: Int32 = -3
    static let invalidSrcRect: Int32 = -4
    static let invalidPath: Int32 = -7
    static let invalidStyle: Int32 = -8
}

extension AixImports {
    private static func canvas(_ instance: AixInstance, _ args: [Value]) -> HostCanvas? {
        instance.descriptors.get(args.i32(0), as: HostCanvas.self)
    }

    private static func color(_ args: [Value], from index: Int) -> CGColor {
        CGColor(
            srgbRed: CGFloat(args.f32(index)) / 255,
            green: CGFloat(args.f32(index + 1)) / 255,
            blue: CGFloat(args.f32(index + 2)) / 255,
            alpha: CGFloat(args.f32(index + 3))
        )
    }

    private static func rect(_ args: [Value], from index: Int) -> CGRect {
        CGRect(
            x: CGFloat(args.f32(index)),
            y: CGFloat(args.f32(index + 1)),
            width: CGFloat(args.f32(index + 2)),
            height: CGFloat(args.f32(index + 3))
        )
    }

    static let canvas: [String: Handler] = canvasDrawHandlers.merging(canvasImageHandlers) { first, _ in first }

    private static let canvasDrawHandlers: [String: Handler] = [
        "new_context": { instance, args in
            guard let canvas = HostCanvas(width: args.f32(0), height: args.f32(1)) else {
                return result(CanvasCode.invalidContext)
            }
            return result(instance.descriptors.add(canvas))
        },
        "set_transform": { instance, args in
            guard let canvas = canvas(instance, args) else { return result(CanvasCode.invalidContext) }
            canvas.transform = CGAffineTransform(translationX: CGFloat(args.f32(1)), y: CGFloat(args.f32(2)))
                .concatenating(CGAffineTransform(scaleX: CGFloat(args.f32(3)), y: CGFloat(args.f32(4))))
                .concatenating(CGAffineTransform(rotationAngle: CGFloat(args.f32(5))))
            return result(0)
        },
        "copy_image": { instance, args in
            guard let canvas = canvas(instance, args) else { return result(CanvasCode.invalidContext) }
            guard let image = instance.descriptors.get(args.i32(1), as: HostImage.self)?.image else {
                return result(CanvasCode.invalidImagePointer)
            }
            guard let cropped = image.cropping(to: rect(args, from: 2).integral) else {
                return result(CanvasCode.invalidSrcRect)
            }
            canvas.draw(cropped, in: rect(args, from: 6))
            return result(0)
        },
        "draw_image": { instance, args in
            guard let canvas = canvas(instance, args) else { return result(CanvasCode.invalidContext) }
            guard let image = instance.descriptors.get(args.i32(1), as: HostImage.self)?.image else {
                return result(CanvasCode.invalidImagePointer)
            }
            canvas.draw(image, in: rect(args, from: 2))
            return result(0)
        },
        "fill": { instance, args in
            guard let canvas = canvas(instance, args) else { return result(CanvasCode.invalidContext) }
            guard let path = try? CanvasPath.read(instance.readResultBytes(at: args.u32(1))) else {
                return result(CanvasCode.invalidPath)
            }
            canvas.fill(path, color: color(args, from: 2))
            return result(0)
        },
        "stroke": { instance, args in
            guard let canvas = canvas(instance, args) else { return result(CanvasCode.invalidContext) }
            guard let path = try? CanvasPath.read(instance.readResultBytes(at: args.u32(1))) else {
                return result(CanvasCode.invalidPath)
            }
            guard let style = try? CanvasPath.strokeStyle(instance.readResultBytes(at: args.u32(2))) else {
                return result(CanvasCode.invalidStyle)
            }
            canvas.stroke(path, style: style)
            return result(0)
        },
        "draw_text": { instance, _ in
            instance.host.log("canvas.draw_text is not supported; text was not drawn")
            return result(0)
        },
        "get_image": { instance, args in
            guard let image = canvas(instance, args)?.context.makeImage() else {
                return result(CanvasCode.invalidContext)
            }
            return result(instance.descriptors.add(HostImage(image: image)))
        },
    ]

    private static let canvasImageHandlers: [String: Handler] = [
        "new_font": { instance, _ in result(instance.descriptors.add(HostFont())) },
        "system_font": { instance, _ in result(instance.descriptors.add(HostFont())) },
        "load_font": { instance, _ in result(instance.descriptors.add(HostFont())) },
        "new_image": { instance, args in
            let bytes = try instance.read(args.u32(0), count: args.int(1))
            guard let image = HostImage(validating: Data(bytes)) else {
                return result(CanvasCode.invalidImage)
            }
            return result(instance.descriptors.add(image))
        },
        "get_image_data": { instance, args in
            guard let data = instance.descriptors.get(args.i32(0), as: HostImage.self)?.encoded else {
                return result(CanvasCode.invalidImagePointer)
            }
            return result(instance.descriptors.add(bytes: Array(data)))
        },
        "get_image_width": { instance, args in
            let width = instance.descriptors.get(args.i32(0), as: HostImage.self)?.width ?? 0
            return [.f32(Float(width).bitPattern)]
        },
        "get_image_height": { instance, args in
            let height = instance.descriptors.get(args.i32(0), as: HostImage.self)?.height ?? 0
            return [.f32(Float(height).bitPattern)]
        },
    ]
}

/// `aidoku::canvas::Path` and `StrokeStyle`, decoded from postcard.
enum CanvasPath {
    static func read(_ bytes: [UInt8]) throws -> CGPath {
        var reader = PostcardReader(bytes)
        let path = CGMutablePath()
        func point() throws -> CGPoint {
            try CGPoint(x: CGFloat(reader.f32()), y: CGFloat(reader.f32()))
        }
        for _ in try 0 ..< (reader.length()) {
            switch try reader.varint() {
            case 0: try path.move(to: point())
            case 1: try path.addLine(to: point())
            case 2: try path.addQuadCurve(to: point(), control: point())
            case 3: try path.addCurve(to: point(), control1: point(), control2: point())
            case 4:
                let center = try point()
                let radius = try CGFloat(reader.f32())
                let start = try CGFloat(reader.f32())
                let sweep = try CGFloat(reader.f32())
                path.addArc(
                    center: center,
                    radius: radius,
                    startAngle: start,
                    endAngle: start + sweep,
                    clockwise: sweep < 0
                )
            case 5: path.closeSubpath()
            case let other: throw PostcardReader.Failure(description: "Unknown path op \(other)")
            }
        }
        return path
    }

    static func strokeStyle(_ bytes: [UInt8]) throws -> HostCanvas.StrokeStyle {
        var reader = PostcardReader(bytes)
        let color = try CGColor(
            srgbRed: CGFloat(reader.f32()) / 255,
            green: CGFloat(reader.f32()) / 255,
            blue: CGFloat(reader.f32()) / 255,
            alpha: CGFloat(reader.f32())
        )
        let width = try CGFloat(reader.f32())
        let cap: CGLineCap = try [.round, .square, .butt][min(Int(reader.varint()), 2)]
        let join: CGLineJoin = try [.round, .bevel, .miter][min(Int(reader.varint()), 2)]
        let miterLimit = try CGFloat(reader.f32())
        let dashes = try reader.array { try CGFloat($0.f32()) }
        let phase = try CGFloat(reader.f32())
        return .init(
            color: color,
            width: width,
            cap: cap,
            join: join,
            miterLimit: miterLimit,
            dashes: dashes,
            dashPhase: phase
        )
    }
}
