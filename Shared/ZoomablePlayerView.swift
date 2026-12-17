import AVFoundation
import SwiftUI
import UIKit

/// The video picture. Handles zoom (finger pinch, trackpad pinch), panning
/// (finger drag, two-finger trackpad drag), keyboard shortcuts and Apple Pencil.
struct ZoomablePlayerView: UIViewControllerRepresentable {
    let player: AVPlayer
    let videoSize: CGSize
    var keyboardActive: Bool
    var fitRequest: Int
    var rotationDegrees: Double = 0
    var onRotate: @MainActor (Double) -> Void = { _ in }
    var onStep: @MainActor (Int) -> Void
    var onTogglePlay: @MainActor () -> Void
    var onSave: @MainActor () -> Void

    func makeUIViewController(context: Context) -> ZoomPlayerController {
        let controller = ZoomPlayerController(player: player, videoSize: videoSize)
        controller.lastFitRequest = fitRequest
        configure(controller)
        return controller
    }

    func updateUIViewController(_ controller: ZoomPlayerController, context: Context) {
        configure(controller)
        if controller.lastFitRequest != fitRequest {
            controller.lastFitRequest = fitRequest
            controller.zoomToFit(animated: true)
        }
        controller.setRotation(rotationDegrees)
        if keyboardActive { controller.claimKeyboard() }
    }

    private func configure(_ controller: ZoomPlayerController) {
        controller.onStep = onStep
        controller.onTogglePlay = onTogglePlay
        controller.onSave = onSave
        controller.onRotate = onRotate
        controller.keyboardActive = keyboardActive
    }
}

final class PlayerLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

final class ZoomPlayerController: UIViewController, UIScrollViewDelegate, UIPencilInteractionDelegate {
    var onStep: @MainActor (Int) -> Void = { _ in }
    var onTogglePlay: @MainActor () -> Void = {}
    var onSave: @MainActor () -> Void = {}
    var onRotate: @MainActor (Double) -> Void = { _ in }
    var keyboardActive = true
    var lastFitRequest = 0

    private let scrollView = UIScrollView()
    private let playerView = PlayerLayerView()
    private let containerView = UIView()
    private var rotation: Double = 0
    private var contentBox: CGSize = .zero
    private let videoSize: CGSize
    private var isAtFit = true
    private var lastBoundsSize: CGSize = .zero

    init(player: AVPlayer, videoSize: CGSize) {
        // The picture is laid out at its real pixel size, so zooming in shows
        // the true original pixels instead of a blurry enlarged preview.
        self.videoSize = (videoSize.width > 0 && videoSize.height > 0) ? videoSize : CGSize(width: 1920, height: 1080)
        super.init(nibName: nil, bundle: nil)
        playerView.playerLayer.player = player
        playerView.playerLayer.videoGravity = .resizeAspect
        playerView.playerLayer.magnificationFilter = .nearest
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        scrollView.frame = view.bounds
        scrollView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scrollView.delegate = self
        scrollView.backgroundColor = .black
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.decelerationRate = .fast
        scrollView.bouncesZoom = true
        view.addSubview(scrollView)

        playerView.bounds = CGRect(origin: .zero, size: videoSize)
        playerView.backgroundColor = .black
        containerView.backgroundColor = .black
        containerView.addSubview(playerView)
        scrollView.addSubview(containerView)
        layoutContainer()

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)

        let pencil = UIPencilInteraction()
        pencil.delegate = self
        view.addInteraction(pencil)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let size = scrollView.bounds.size
        guard size.width > 0, size.height > 0, size != lastBoundsSize else { return }
        lastBoundsSize = size
        let fit = fitScale()
        scrollView.minimumZoomScale = fit
        // Up to 12 points per original video pixel.
        scrollView.maximumZoomScale = max(fit * 4, 12)
        if isAtFit || scrollView.zoomScale < fit {
            scrollView.zoomScale = fit
            isAtFit = true
        }
        centerContent()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if keyboardActive { becomeFirstResponder() }
    }

    // MARK: Zoom

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { containerView }

    private func fitScale() -> CGFloat {
        let size = scrollView.bounds.size
        guard contentBox.width > 0, contentBox.height > 0 else { return 1 }
        return min(size.width / contentBox.width, size.height / contentBox.height)
    }

    /// Sizes the zoomable area to hold the turned picture, at real pixel size.
    private func layoutContainer() {
        let (w, h) = FrameSaver.rotatedBounds(width: Double(videoSize.width), height: Double(videoSize.height), degrees: rotation)
        contentBox = CGSize(width: max(w, 1), height: max(h, 1))
        scrollView.minimumZoomScale = min(scrollView.minimumZoomScale, 0.0001)
        scrollView.zoomScale = 1
        containerView.transform = .identity
        containerView.frame = CGRect(origin: .zero, size: contentBox)
        playerView.center = CGPoint(x: contentBox.width / 2, y: contentBox.height / 2)
        playerView.transform = CGAffineTransform(rotationAngle: CGFloat(rotation * .pi / 180))
        scrollView.contentSize = contentBox
    }

    func setRotation(_ degrees: Double) {
        guard abs(degrees - rotation) > 0.0001 else { return }
        rotation = degrees
        layoutContainer()
        let fit = fitScale()
        scrollView.minimumZoomScale = fit
        scrollView.maximumZoomScale = max(fit * 4, 12)
        scrollView.zoomScale = fit
        isAtFit = true
        centerContent()
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) { centerContent() }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        isAtFit = scale <= scrollView.minimumZoomScale * 1.001
    }

    private func centerContent() {
        let bounds = scrollView.bounds.size
        let content = scrollView.contentSize
        let x = max(0, (bounds.width - content.width) / 2)
        let y = max(0, (bounds.height - content.height) / 2)
        scrollView.contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
    }

    func zoomToFit(animated: Bool) {
        scrollView.setZoomScale(scrollView.minimumZoomScale, animated: animated)
        isAtFit = true
    }

    private func zoom(by factor: CGFloat) {
        let target = min(max(scrollView.zoomScale * factor, scrollView.minimumZoomScale), scrollView.maximumZoomScale)
        let visible = CGPoint(x: scrollView.bounds.midX, y: scrollView.bounds.midY)
        let center = scrollView.convert(visible, to: containerView)
        zoom(to: target, around: center)
    }

    private func zoom(to scale: CGFloat, around point: CGPoint) {
        let size = CGSize(width: scrollView.bounds.width / scale, height: scrollView.bounds.height / scale)
        let rect = CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2,
                          width: size.width, height: size.height)
        scrollView.zoom(to: rect, animated: true)
        isAtFit = scale <= scrollView.minimumZoomScale * 1.001
    }

    @objc private func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
        if scrollView.zoomScale > scrollView.minimumZoomScale * 1.01 {
            zoomToFit(animated: true)
        } else {
            let target = min(scrollView.maximumZoomScale, max(scrollView.minimumZoomScale * 4, 1))
            zoom(to: target, around: gesture.location(in: containerView))
        }
    }

    // MARK: Keyboard (Magic Keyboard)

    override var canBecomeFirstResponder: Bool { true }

    func claimKeyboard() {
        guard !isFirstResponder else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.keyboardActive, self.view.window != nil else { return }
            self.becomeFirstResponder()
        }
    }

    override var keyCommands: [UIKeyCommand]? {
        func command(_ input: String, _ modifiers: UIKeyModifierFlags, _ title: String, _ action: Selector) -> UIKeyCommand {
            let c = UIKeyCommand(title: title, action: action, input: input, modifierFlags: modifiers)
            c.wantsPriorityOverSystemBehavior = true
            c.allowsAutomaticMirroring = false
            return c
        }
        return [
            command(UIKeyCommand.inputRightArrow, [], "Next Frame", #selector(nextFrame)),
            command(UIKeyCommand.inputLeftArrow, [], "Previous Frame", #selector(previousFrame)),
            command(UIKeyCommand.inputRightArrow, .shift, "Forward 10 Frames", #selector(forwardTen)),
            command(UIKeyCommand.inputLeftArrow, .shift, "Back 10 Frames", #selector(backTen)),
            command(" ", [], "Play / Pause", #selector(togglePlayKey)),
            command("s", .command, "Save Frame", #selector(saveKey)),
            command("\r", [], "Save Frame", #selector(saveKey)),
            command("=", .command, "Zoom In", #selector(zoomInKey)),
            command("-", .command, "Zoom Out", #selector(zoomOutKey)),
            command("0", .command, "Fit to Screen", #selector(fitKey)),
            command("[", [], "Rotate Left 15°", #selector(rotateLeftKey)),
            command("]", [], "Rotate Right 15°", #selector(rotateRightKey)),
        ]
    }

    @objc private func nextFrame() { onStep(1) }
    @objc private func previousFrame() { onStep(-1) }
    @objc private func forwardTen() { onStep(10) }
    @objc private func backTen() { onStep(-10) }
    @objc private func togglePlayKey() { onTogglePlay() }
    @objc private func saveKey() { onSave() }
    @objc private func zoomInKey() { zoom(by: 1.5) }
    @objc private func zoomOutKey() { zoom(by: 1 / 1.5) }
    @objc private func fitKey() { zoomToFit(animated: true) }
    @objc private func rotateLeftKey() { onRotate(-15) }
    @objc private func rotateRightKey() { onRotate(15) }

    // MARK: Apple Pencil — double-tap = next frame, squeeze = save

    func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
        onStep(1)
    }

    @available(iOS 17.5, *)
    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
        onStep(1)
    }

    @available(iOS 17.5, *)
    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        if squeeze.phase == .ended { onSave() }
    }
}
