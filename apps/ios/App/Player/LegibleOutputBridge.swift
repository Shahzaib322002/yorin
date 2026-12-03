import AVFoundation
import Foundation

/// Embedded subtitle renditions (HLS WebVTT) without AVPlayer drawing them: an `AVPlayerItemLegibleOutput` with
/// native rendering suppressed hands the lines to `onLines`, and the player model turns them into cues for our
/// overlay. Deliveries come up to a few seconds early with their own item time, so a negative delay still works.
final class LegibleOutputBridge: NSObject, AVPlayerItemLegibleOutputPushDelegate {
    static let advanceSeconds: TimeInterval = 4

    private let onLines: @MainActor ([String], Int64) -> Void

    init(onLines: @escaping @MainActor ([String], Int64) -> Void) {
        self.onLines = onLines
    }

    @MainActor
    func makeOutput() -> AVPlayerItemLegibleOutput {
        let output = AVPlayerItemLegibleOutput(mediaSubtypesForNativeRepresentation: [])
        output.suppressesPlayerRendering = true
        output.advanceIntervalForDelegateInvocation = Self.advanceSeconds
        output.setDelegate(self, queue: .main)
        return output
    }

    nonisolated func legibleOutput(
        _: AVPlayerItemLegibleOutput,
        didOutputAttributedStrings strings: [NSAttributedString],
        nativeSampleBuffers _: [Any],
        forItemTime itemTime: CMTime
    ) {
        let lines = strings.map(\.string)
        let time = AVPlayerEngine.ms(itemTime)
        // The delegate queue is the main queue.
        MainActor.assumeIsolated { onLines(lines, time) }
    }
}
