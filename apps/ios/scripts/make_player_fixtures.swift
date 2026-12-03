// Generates the player's debug fixtures (App/Player/PlayerFixtures): a short silent MP4, the same clip as
// fragmented-MP4 HLS (master + media playlist, init segment, 2 s segments) and a WebVTT file. Run on macOS:
//   swift scripts/make_player_fixtures.swift App/Player/PlayerFixtures
// Each second has its own colour and a bar that grows across the frame, so seeks are easy to see.

import AVFoundation
import CoreGraphics
import Foundation

let outDir = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "App/Player/PlayerFixtures")
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

let width = 160
let height = 90
let fps: Int32 = 12
let seconds = 12

func settings() -> [String: Any] {
    [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: width,
        AVVideoHeightKey: height,
        AVVideoCompressionPropertiesKey: [
            AVVideoAverageBitRateKey: 60000,
            AVVideoMaxKeyFrameIntervalKey: Int(fps) * 2,
            AVVideoProfileLevelKey: AVVideoProfileLevelH264BaselineAutoLevel,
        ],
    ]
}

func frame(_ index: Int, pool: CVPixelBufferPool) -> CVPixelBuffer {
    var buffer: CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
    let pixel = buffer!
    CVPixelBufferLockBaseAddress(pixel, [])
    let context = CGContext(
        data: CVPixelBufferGetBaseAddress(pixel), width: width, height: height, bitsPerComponent: 8,
        bytesPerRow: CVPixelBufferGetBytesPerRow(pixel), space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
    )!
    let second = index / Int(fps)
    let hue = CGFloat(second % 6) / 6
    let colors: [(CGFloat, CGFloat, CGFloat)] = [
        (0.85, 0.2, 0.25), (0.95, 0.6, 0.15), (0.3, 0.7, 0.3), (0.2, 0.55, 0.85), (0.5, 0.3, 0.8), (0.2, 0.2, 0.25),
    ]
    let color = colors[Int(hue * 6) % colors.count]
    context.setFillColor(red: color.0, green: color.1, blue: color.2, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.setFillColor(red: 1, green: 1, blue: 1, alpha: 0.9)
    let progress = CGFloat(index) / CGFloat(Int(fps) * seconds)
    context.fill(CGRect(x: 0, y: 8, width: CGFloat(width) * progress, height: 6))
    // One white block per second, so the second shows without text rendering.
    for block in 0 ... second {
        context.fill(CGRect(x: 6 + block * 12, y: height - 24, width: 8, height: 12))
    }
    CVPixelBufferUnlockBaseAddress(pixel, [])
    return pixel
}

func write(to writer: AVAssetWriter) {
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings())
    input.expectsMediaDataInRealTime = false
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: width,
        kCVPixelBufferHeightKey as String: height,
    ])
    writer.add(input)
    writer.startWriting()
    writer.startSession(atSourceTime: .zero)
    for index in 0 ..< Int(fps) * seconds {
        while !input.isReadyForMoreMediaData {
            Thread.sleep(forTimeInterval: 0.005)
        }
        adaptor.append(frame(index, pool: adaptor.pixelBufferPool!), withPresentationTime: CMTime(
            value: CMTimeValue(index),
            timescale: fps
        ))
    }
    input.markAsFinished()
    let done = DispatchSemaphore(value: 0)
    writer.finishWriting { done.signal() }
    done.wait()
    if let error = writer.error {
        print("write failed: \(error)")
    }
}

// MP4
let mp4 = outDir.appendingPathComponent("clip.mp4")
try? FileManager.default.removeItem(at: mp4)
write(to: try AVAssetWriter(outputURL: mp4, fileType: .mp4))

// HLS (fragmented MP4)
final class Segments: NSObject, AVAssetWriterDelegate {
    var index = 0
    var lines: [String] = []

    func assetWriter(
        _: AVAssetWriter,
        didOutputSegmentData data: Data,
        segmentType: AVAssetSegmentType,
        segmentReport: AVAssetSegmentReport?
    ) {
        if segmentType == .initialization {
            try? data.write(to: outDir.appendingPathComponent("init.mp4"))
            return
        }
        let name = "seg\(index).m4s"
        index += 1
        try? data.write(to: outDir.appendingPathComponent(name))
        let duration = segmentReport?.trackReports.first.map { CMTimeGetSeconds($0.duration) } ?? 2
        lines.append(String(format: "#EXTINF:%.3f,", duration))
        lines.append(name)
    }
}

let segments = Segments()
let hlsWriter = AVAssetWriter(contentType: .mpeg4Movie)
hlsWriter.outputFileTypeProfile = .mpeg4AppleHLS
hlsWriter.preferredOutputSegmentInterval = CMTime(seconds: 2, preferredTimescale: 600)
hlsWriter.initialSegmentStartTime = .zero
hlsWriter.delegate = segments
write(to: hlsWriter)

let media = ["#EXTM3U", "#EXT-X-VERSION:7", "#EXT-X-TARGETDURATION:3", "#EXT-X-PLAYLIST-TYPE:VOD",
             "#EXT-X-MAP:URI=\"init.mp4\""] + segments.lines + ["#EXT-X-ENDLIST", ""]
try media.joined(separator: "\n").write(to: outDir.appendingPathComponent("media.m3u8"), atomically: true, encoding: .utf8)
let master = """
#EXTM3U
#EXT-X-VERSION:7
#EXT-X-STREAM-INF:BANDWIDTH=90000,RESOLUTION=160x90,CODECS="avc1.42c00c"
media.m3u8

"""
try master.write(to: outDir.appendingPathComponent("master.m3u8"), atomically: true, encoding: .utf8)

var vtt = "WEBVTT\n\n"
for second in stride(from: 0, to: seconds, by: 2) {
    vtt += String(format: "00:00:%02d.000 --> 00:00:%02d.800\n", second, second + 1)
    vtt += "Subtitle cue at \(second) s\n\n"
}
try vtt.write(to: outDir.appendingPathComponent("clip.vtt"), atomically: true, encoding: .utf8)
print("wrote fixtures to \(outDir.path)")
