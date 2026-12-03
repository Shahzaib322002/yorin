import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - WebView runs

/// A page an extension wants run in a real browser: J2K extensions' `runWebView`, reduced to
/// what an iOS WebView offers. The app implements `WebViewRunner` with a hidden WKWebView.
public struct WebViewRequest: Codable, Sendable, Hashable {
    public var url: String
    public var userAgent: String?
    public var headers: [String: String]?
    /// Injected before the page's own scripts. It may call `__tachiyomi.post(text)` to hand
    /// back data and `__tachiyomi.done()` to end the run.
    public var script: String?
    /// Evaluated every half second after load; a non-empty string result ends the run.
    public var pollScript: String?
    public var timeoutMs: Int
    public var loadImages: Bool?
    /// Shows the page so the user can solve a captcha by hand.
    public var visible: Bool?

    public init(
        url: String,
        userAgent: String? = nil,
        script: String? = nil,
        pollScript: String? = nil,
        timeoutMs: Int = 30000
    ) {
        self.url = url
        self.userAgent = userAgent
        self.script = script
        self.pollScript = pollScript
        self.timeoutMs = timeoutMs
    }
}

public struct WebViewResult: Codable, Sendable, Hashable {
    public var payloads: [String]
    /// The poll script's result, if one ended the run.
    public var result: String?
    public var html: String
    public var url: String
    public var timedOut: Bool

    public init(payloads: [String], result: String?, html: String, url: String, timedOut: Bool) {
        self.payloads = payloads
        self.result = result
        self.html = html
        self.url = url
        self.timedOut = timedOut
    }
}

public protocol WebViewRunner: Sendable {
    func run(_ request: WebViewRequest) async throws -> WebViewResult
}

// MARK: - Image transforms

/// Tile moves that unscramble an image, as extensions describe them: the output size and, for
/// each tile, where it is in the source and where it goes. The app draws them with Core
/// Graphics (upstream does the same with Android's Canvas).
public struct ImageTransform: Codable, Sendable, Hashable {
    public struct Tile: Codable, Sendable, Hashable {
        public var sx: Double
        public var sy: Double
        public var sw: Double
        public var sh: Double
        public var dx: Double
        public var dy: Double
        public var dw: Double?
        public var dh: Double?

        public init(
            sx: Double,
            sy: Double,
            sw: Double,
            sh: Double,
            dx: Double,
            dy: Double,
            dw: Double? = nil,
            dh: Double? = nil
        ) {
            self.sx = sx
            self.sy = sy
            self.sw = sw
            self.sh = sh
            self.dx = dx
            self.dy = dy
            self.dw = dw
            self.dh = dh
        }
    }

    public var width: Double
    public var height: Double
    public var tiles: [Tile]

    public init(width: Double, height: Double, tiles: [Tile]) {
        self.width = width
        self.height = height
        self.tiles = tiles
    }
}

public enum ImageTools {
    public struct Failure: Error, Equatable {
        public let reason: String
    }

    /// Pixel size of an encoded image, without decoding it.
    public static func size(of data: Data) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (width, height)
    }

    /// Draws `transform`'s tiles from `data` into a new PNG.
    public static func apply(_ transform: ImageTransform, to data: Data) throws -> Data {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw Failure(reason: "undecodable image") }
        let width = Int(transform.width)
        let height = Int(transform.height)
        guard width > 0, height > 0, let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { throw Failure(reason: "invalid output size") }
        for tile in transform.tiles {
            // Core Graphics' origin is bottom-left; tiles use top-left like Android's Canvas.
            let crop = CGRect(x: tile.sx, y: tile.sy, width: tile.sw, height: tile.sh)
            guard let piece = image.cropping(to: crop) else { continue }
            let destination = CGRect(
                x: tile.dx,
                y: Double(height) - tile.dy - (tile.dh ?? tile.sh),
                width: tile.dw ?? tile.sw,
                height: tile.dh ?? tile.sh
            )
            context.draw(piece, in: destination)
        }
        guard let output = context.makeImage() else { throw Failure(reason: "drawing failed") }
        let encoded = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(encoded, UTType.png.identifier as CFString, 1, nil)
        else {
            throw Failure(reason: "encoder unavailable")
        }
        CGImageDestinationAddImage(destination, output, nil)
        guard CGImageDestinationFinalize(destination) else { throw Failure(reason: "encoding failed") }
        return encoded as Data
    }
}
