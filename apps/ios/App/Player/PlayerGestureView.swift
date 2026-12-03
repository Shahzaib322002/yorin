import Observation
import SwiftUI
import UIKit

/// What the gestures show while they act: the seek ripple, the brightness or volume level, the scrub bubble and
/// the 2× badge.
@MainActor
@Observable
final class PlayerGestureHUD {
    enum Level: Equatable {
        case brightness(Double)
        case volume(Double)
    }

    struct Ripple: Equatable {
        var side: PlayerTapZone
        var seconds: Int
        var id: Int
    }

    var ripple: Ripple?
    var level: Level?
    var scrubTargetMs: Int64?
    var boosted = false
    /// While locked, a tap shows the unlock button for a moment.
    var lockHint = false
}

/// All of the player's touch handling in one UIKit view (so taps act without SwiftUI's double-tap delay): tap zones
/// with stacked double-tap seek, vertical brightness/volume, horizontal scrub, long-press 2× and pinch zoom.
struct PlayerGestureLayer: UIViewRepresentable {
    let model: PlayerModel
    let hud: PlayerGestureHUD

    func makeUIView(context _: Context) -> PlayerGestureView {
        PlayerGestureView(model: model, hud: hud)
    }

    func updateUIView(_ view: PlayerGestureView, context _: Context) {
        view.model = model
    }
}

@MainActor
final class PlayerGestureView: UIView {
    var model: PlayerModel
    let hud: PlayerGestureHUD
    let volume = SystemVolume()
    private var tracker: DoubleTapSeekTracker
    private var commitSeek: DispatchWorkItem?
    private var singleTap: DispatchWorkItem?
    private var hudHide: DispatchWorkItem?
    private var panMode: PanMode?
    private var panStart: Double = 0
    private var panStartMs: Int64 = 0
    private var zoomStart: Double = 1
    private var rateBeforeBoost: Float = 1
    private var rippleID = 0

    private enum PanMode {
        case brightness, volume, scrub
    }

    init(model: PlayerModel, hud: PlayerGestureHUD) {
        self.model = model
        self.hud = hud
        tracker = DoubleTapSeekTracker(step: model.settings.doubleTapStep)
        super.init(frame: .zero)
        backgroundColor = .clear
        addSubview(volume.view)
        addRecognizers()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private func addRecognizers() {
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        pan.maximumNumberOfTouches = 1
        let press = UILongPressGestureRecognizer(target: self, action: #selector(pressed(_:)))
        press.minimumPressDuration = 0.45
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:)))
        for recognizer in [tap, pan, press, pinch] {
            addGestureRecognizer(recognizer)
        }
    }

    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard !model.locked else { return false }
        guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
        // Leave the screen edges to the system (Control Center, the home indicator).
        let start = pan.location(in: self)
        return start.y > 30 && start.y < bounds.height - 30
    }

    // MARK: Taps

    @objc private func tapped(_ recognizer: UITapGestureRecognizer) {
        if model.locked {
            showLockHint()
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        tracker.step = model.settings.doubleTapStep
        let zone = PlayerTapZone.zone(x: recognizer.location(in: self).x, width: bounds.width)
        switch tracker.tap(zone, at: now) {
        case .toggleControls:
            singleTap?.cancel()
            model.toggleControls()
        case .pendingSingle:
            singleTap?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self, tracker.isAlone(tapTime: now, at: ProcessInfo.processInfo.systemUptime) else { return }
                tracker.reset()
                model.toggleControls()
            }
            singleTap = work
            DispatchQueue.main.asyncAfter(deadline: .now() + DoubleTapSeekTracker.doubleTapWindow, execute: work)
        case let .seek(total):
            singleTap?.cancel()
            seekStreak(side: zone, total: total)
        }
    }

    private func seekStreak(side: PlayerTapZone, total: Int) {
        rippleID += 1
        hud.ripple = PlayerGestureHUD.Ripple(side: side, seconds: total, id: rippleID)
        Haptics.play(.selection)
        commitSeek?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            model.seek(byMs: Int64(total) * 1000)
            tracker.reset()
            let id = rippleID
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                if self?.hud.ripple?.id == id {
                    self?.hud.ripple = nil
                }
            }
        }
        commitSeek = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    private func showLockHint() {
        hud.lockHint = true
        hudHide?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.hud.lockHint = false }
        hudHide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: work)
    }

    // MARK: Pans

    @objc private func panned(_ recognizer: UIPanGestureRecognizer) {
        let translation = recognizer.translation(in: self)
        switch recognizer.state {
        case .began:
            beginPan(at: recognizer.location(in: self), translation: translation)
        case .changed:
            updatePan(translation)
        case .ended, .cancelled, .failed:
            endPan(commit: recognizer.state == .ended)
        default:
            break
        }
    }

    private func beginPan(at point: CGPoint, translation: CGPoint) {
        if PlayerGestureMath.isHorizontal(translation) {
            panMode = .scrub
            panStartMs = model.engine.positionMs
            model.scrubbing = true
        } else if point.x < bounds.width / 2 {
            panMode = .brightness
            panStart = Double(window?.windowScene?.screen.brightness ?? 0.5)
        } else {
            panMode = .volume
            // Above 1 is the boost on top of a full system volume.
            panStart = Double(volume.value) + (model.volumeBoost - 1)
        }
    }

    private func updatePan(_ translation: CGPoint) {
        switch panMode {
        case .scrub:
            hud.scrubTargetMs = PlayerGestureMath.scrubTarget(
                startMs: panStartMs,
                translation: translation.x,
                width: bounds.width,
                durationMs: model.durationMs
            )
        case .brightness:
            let level = PlayerGestureMath.level(from: panStart, translation: translation.y, height: bounds.height)
            window?.windowScene?.screen.brightness = CGFloat(level)
            hud.level = .brightness(level)
        case .volume:
            let upper = model.canBoostVolume ? 2.0 : 1.0
            let level = PlayerGestureMath.level(
                from: panStart,
                translation: translation.y,
                height: bounds.height,
                upper: upper
            )
            volume.value = Float(min(level, 1))
            model.setVolumeBoost(max(1, level))
            hud.level = .volume(level)
        case nil:
            break
        }
    }

    private func endPan(commit: Bool) {
        if panMode == .scrub {
            if commit, let target = hud.scrubTargetMs {
                model.seek(toMs: target)
            }
            model.scrubbing = false
            hud.scrubTargetMs = nil
        }
        panMode = nil
        let work = DispatchWorkItem { [weak self] in self?.hud.level = nil }
        hudHide?.cancel()
        hudHide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    // MARK: Long press and pinch

    @objc private func pressed(_ recognizer: UILongPressGestureRecognizer) {
        switch recognizer.state {
        case .began:
            guard model.isPlaying else { return }
            rateBeforeBoost = model.rate
            model.setRate(2)
            hud.boosted = true
            Haptics.play(.press)
        case .ended, .cancelled, .failed:
            guard hud.boosted else { return }
            model.setRate(rateBeforeBoost)
            hud.boosted = false
        default:
            break
        }
    }

    @objc private func pinched(_ recognizer: UIPinchGestureRecognizer) {
        switch recognizer.state {
        case .began:
            zoomStart = model.zoom
        case .changed:
            model.zoom = PlayerGestureMath.clampZoom(zoomStart * Double(recognizer.scale))
        case .ended, .cancelled:
            if model.zoom < 1.08 {
                model.zoom = 1
            }
        default:
            break
        }
    }
}
