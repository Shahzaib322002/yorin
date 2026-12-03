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

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        metalLayer.frame = bounds
        CATransaction.commit()
    }

    /// Width over height, for Stretch.
    var aspect: Double {
        bounds.height > 0 ? Double(bounds.width / bounds.height) : 16.0 / 9.0
    }
}

/// Puts an engine's own video view (mpv) on screen, with the fit mode and pinch zoom.
struct EngineVideoSurface: UIViewRepresentable {
    let view: UIView
    let fit: VideoFit
    let zoom: Double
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

    func updateUIView(_ host: UIView, context _: Context) {
        if view.superview !== host {
            view.removeFromSuperview()
            view.frame = host.bounds
            host.addSubview(view)
        }
        setFit(fit)
        view.transform = CGAffineTransform(scaleX: zoom, y: zoom)
    }
}
