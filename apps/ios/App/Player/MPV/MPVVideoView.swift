import QuartzCore
import SwiftUI
import UIKit

/// mpv draws here: a Metal layer that MoltenVK renders into (mpv's `gpu-next` output over Vulkan).
final class MPVMetalLayer: CAMetalLayer {
    /// MoltenVK sometimes sets a 1×1 drawable to finish a presentation, which flickers and can stick
    /// (mpv-player/mpv#13651): only real sizes are taken.
    override var drawableSize: CGSize {
        get { super.drawableSize }
        set {
            if Int(newValue.width) > 1, Int(newValue.height) > 1 {
                super.drawableSize = newValue
            }
        }
    }
}

/// The view that holds mpv's layer, sized with the view. Touches go to the gesture layer above it.
final class MPVVideoView: UIView {
    let metalLayer = MPVMetalLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        isUserInteractionEnabled = false
        metalLayer.contentsScale = UIScreen.main.nativeScale
        metalLayer.framebufferOnly = true
        metalLayer.backgroundColor = UIColor.black.cgColor
        layer.addSublayer(metalLayer)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// Called with the new size when the view changes size (rotation, full screen), so mpv redraws a
    /// paused frame at it.
    var onResize: ((CGSize) -> Void)?
    private var lastSize: CGSize = .zero

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        metalLayer.frame = bounds
        // MoltenVK set the drawable size explicitly, so the layer no longer follows its bounds on its own; mpv reads
        // this size when it reconfigures (`MPVEngine.viewResized`).
        metalLayer.drawableSize = CGSize(
            width: bounds.width * metalLayer.contentsScale,
            height: bounds.height * metalLayer.contentsScale
        )
        CATransaction.commit()
        // MoltenVK rebuilds its swapchain at the layer's new size on the next frame it draws; a paused video draws
        // none, so mpv is told (`MPVEngine.viewResized`).
        let size = bounds.size
        if size != lastSize, size.width > 1, size.height > 1 {
            lastSize = size
            onResize?(size)
        }
    }

    /// Width over height, for Stretch.
    var aspect: Double {
        bounds.height > 0 ? Double(bounds.width / bounds.height) : 16.0 / 9.0
    }
}

/// Puts an engine's own video view (mpv) on screen, with the fit mode; it fills the host with autoresizing, so it
/// keeps an identity transform (pinch zoom scales the SwiftUI view).
struct EngineVideoSurface: UIViewRepresentable {
    let view: UIView
    let fit: VideoFit
    let setFit: (VideoFit) -> Void

    func makeUIView(context _: Context) -> UIView {
        let host = UIView()
        host.backgroundColor = .black
        host.isUserInteractionEnabled = false
        view.removeFromSuperview()
        view.frame = host.bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.addSubview(view)
        return host
    }

    func updateUIView(_ host: UIView, context: Context) {
        if view.superview !== host {
            view.removeFromSuperview()
            view.transform = .identity
            view.frame = host.bounds
            view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            host.addSubview(view)
        }
        // Only a changed fit: every SwiftUI update setting it again would undo a resize in progress.
        if context.coordinator.fit != fit {
            context.coordinator.fit = fit
            setFit(fit)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    final class Coordinator {
        var fit: VideoFit?
    }
}

/// How a new view size reaches mpv (`MPVEngine.viewResized`).
enum MPVResize {
    /// The aspect override that forces a reconfiguration: 0.01 % off the video's own, too little to see.
    static func nudgedAspect(_ aspect: Double) -> Double {
        aspect * 1.0001
    }

    /// How long the nudged aspect stays before the real one returns.
    static let settleMs = 120
}
