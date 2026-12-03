import Accelerate
import AVFoundation
import MediaToolbox
import os

/// Volume above 100%: an `MTAudioProcessingTap` on the item's audio mix multiplies the samples (clipped to ±1).
///
/// AVPlayer's own volume stops at 1, and the system volume is already at its top when a boost is wanted, so the
/// gain has to be applied to the samples. Audio mixes only work for file-based items (MP4); AVFoundation ignores
/// them for HTTP Live Streaming, so HLS streams stay at 100% and the gesture says so.
final class AudioBoostTap: @unchecked Sendable {
    /// Read on the audio thread, written from the main actor.
    private struct State {
        var gain: Float = 1
        var isFloat = true
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    var gain: Float {
        get { state.withLock { $0.gain } }
        set { state.withLock { $0.gain = min(max(newValue, 1), 2) } }
    }

    /// An audio mix for `tracks` that runs every buffer through this tap; nil when the tap can't be made.
    func audioMix(for tracks: [AVAssetTrack]) -> AVAudioMix? {
        guard !tracks.isEmpty else { return nil }
        var parameters: [AVAudioMixInputParameters] = []
        for track in tracks {
            guard let tap = makeTap() else { return nil }
            let input = AVMutableAudioMixInputParameters(track: track)
            input.audioTapProcessor = tap
            parameters.append(input)
        }
        let mix = AVMutableAudioMix()
        mix.inputParameters = parameters
        return mix
    }

    private func makeTap() -> MTAudioProcessingTap? {
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: Unmanaged.passRetained(self).toOpaque(),
            init: { _, clientInfo, storageOut in
                storageOut.pointee = clientInfo
            },
            finalize: { tap in
                Unmanaged<AudioBoostTap>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release()
            },
            prepare: { tap, _, format in
                let boost = Unmanaged<AudioBoostTap>.fromOpaque(MTAudioProcessingTapGetStorage(tap))
                    .takeUnretainedValue()
                let description = format.pointee
                let isFloat = description.mFormatFlags & kAudioFormatFlagIsFloat != 0 && description
                    .mBitsPerChannel == 32
                boost.state.withLock { $0.isFloat = isFloat }
            },
            unprepare: nil,
            process: { tap, frames, _, bufferList, framesOut, flagsOut in
                guard MTAudioProcessingTapGetSourceAudio(tap, frames, bufferList, flagsOut, nil, framesOut) == noErr
                else { return }
                let boost = Unmanaged<AudioBoostTap>.fromOpaque(MTAudioProcessingTapGetStorage(tap))
                    .takeUnretainedValue()
                let current = boost.state.withLock { $0 }
                guard current.isFloat, current.gain > 1.001 else { return }
                AudioBoostTap.apply(gain: current.gain, to: UnsafeMutableAudioBufferListPointer(bufferList))
            }
        )
        var tap: MTAudioProcessingTap?
        let status = MTAudioProcessingTapCreate(
            kCFAllocatorDefault,
            &callbacks,
            kMTAudioProcessingTapCreationFlag_PostEffects,
            &tap
        )
        guard status == noErr, let tap else {
            // The init callback never ran, so the retain for clientInfo is still ours to drop.
            Unmanaged<AudioBoostTap>.passUnretained(self).release()
            return nil
        }
        return tap
    }

    /// Multiplies 32-bit float samples by `gain` and clips them to ±1.
    static func apply(gain: Float, to buffers: UnsafeMutableAudioBufferListPointer) {
        var gain = gain
        var low: Float = -1
        var high: Float = 1
        for buffer in buffers {
            guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let count = vDSP_Length(Int(buffer.mDataByteSize) / MemoryLayout<Float>.size)
            vDSP_vsmul(data, 1, &gain, data, 1, count)
            vDSP_vclip(data, 1, &low, &high, data, 1, count)
        }
    }
}
