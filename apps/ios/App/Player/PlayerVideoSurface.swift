import AVFoundation
import AVKit
import Observation
import SwiftUI
import UIKit

/// Picture in Picture for the player layer. Starts on its own when the app goes to the background from inline
/// playback; the PiP button starts it by hand.
@MainActor
@Observable
final class PlayerPiP: NSObject, AVPictureInPictureControllerDelegate {
    @ObservationIgnored private(set) var controller: AVPictureInPictureController?
    var isPossible = false
    var isActive = false
    @ObservationIgnored private var possibleObservation: NSKeyValueObservation?
    /// Called when PiP asks to return to the app.
    @ObservationIgnored var onRestore: (() -> Void)?
    @ObservationIgnored var onStateChange: ((Bool) -> Void)?
    /// Settings → Watching: start on its own when the app leaves during playback.
    @ObservationIgnored private var automatic = true

    func setAutomatic(_ on: Bool) {
        automatic = on
        controller?.canStartPictureInPictureAutomaticallyFromInline = on
    }

    static var isSupported: Bool {
        AVPictureInPictureController.isPictureInPictureSupported()
    }

    func attach(_ layer: AVPlayerLayer) {
        guard Self.isSupported, controller == nil, let controller = AVPictureInPictureController(playerLayer: layer)
        else { return }
        controller.canStartPictureInPictureAutomaticallyFromInline = automatic
        controller.delegate = self
        self.controller = controller
        possibleObservation = controller.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { pip, _ in
            let possible = pip.isPictureInPicturePossible
            Task { @MainActor [weak self] in self?.isPossible = possible }
        }
    }

    func toggle() {
        guard let controller else { return }
        if controller.isPictureInPictureActive {
            controller.stopPictureInPicture()
        } else {
            controller.startPictureInPicture()
        }
    }

    nonisolated func pictureInPictureControllerDidStartPictureInPicture(_: AVPictureInPictureController) {
        Task { @MainActor in
            isActive = true
            onStateChange?(true)
        }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_: AVPictureInPictureController) {
        Task { @MainActor in
            isActive = false
            onStateChange?(false)
        }
    }

    nonisolated func pictureInPictureController(
        _: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        completionHandler(true)
        Task { @MainActor in onRestore?() }
    }
}

/// The video: an `AVPlayerLayer` with the fit mode as its gravity. The layer is the view's own, so it takes every
/// new size (rotation, full screen) without an animation lag; pinch zoom scales the SwiftUI view around it.
struct PlayerVideoSurface: UIViewRepresentable {
    let player: AVPlayer?
    let fit: VideoFit
    let pip: PlayerPiP

    func makeUIView(context _: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.playerLayer.player = player
        pip.attach(view.playerLayer)
        return view
    }

    func updateUIView(_ view: PlayerLayerView, context _: Context) {
        if view.playerLayer.player !== player {
            view.playerLayer.player = player
        }
        let gravity: AVLayerVideoGravity = switch fit {
        case .fit: .resizeAspect
        case .fill: .resizeAspectFill
        case .stretch: .resize
        }
        if view.playerLayer.videoGravity != gravity {
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.25)
            view.playerLayer.videoGravity = gravity
            CATransaction.commit()
        }
    }
}

final class PlayerLayerView: UIView {
    override static var layerClass: AnyClass {
        AVPlayerLayer.self
    }

    var playerLayer: AVPlayerLayer {
        // swiftlint:disable:next force_cast
        layer as! AVPlayerLayer
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is not supported")
    }
}

/// The AirPlay route picker in the reader's round-button style.
struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context _: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .white
        view.activeTintColor = .systemBlue
        view.prioritizesVideoDevices = true
        return view
    }

    func updateUIView(_: AVRoutePickerView, context _: Context) {}
}
