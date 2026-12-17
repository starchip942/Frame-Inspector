import AVFoundation
import SwiftUI
import UIKit

/// CapCut-style timeline: a strip of thumbnails that moves under a fixed playhead.
/// Pinch it (fingers or trackpad) to zoom: the more you zoom in, the finer the control,
/// down to one frame per thumbnail.
struct TimelineView: UIViewRepresentable {
    let asset: AVAsset
    let totalFrames: Int
    let frameRate: Double
    let aspect: CGFloat
    let currentFrame: Int
    var onScrub: @MainActor (Int) -> Void
    var onScrubStart: @MainActor () -> Void

    func makeUIView(context: Context) -> TimelineScrollView {
        let view = TimelineScrollView(asset: asset, totalFrames: totalFrames, frameRate: frameRate, aspect: aspect)
        view.onScrub = onScrub
        view.onScrubStart = onScrubStart
        return view
    }

    func updateUIView(_ view: TimelineScrollView, context: Context) {
        view.onScrub = onScrub
        view.onScrubStart = onScrubStart
        view.show(frame: currentFrame)
    }
}

final class TimelineScrollView: UIView, UIScrollViewDelegate {
    var onScrub: @MainActor (Int) -> Void = { _ in }
    var onScrubStart: @MainActor () -> Void = {}

    // Layout
    private let rulerHeight: CGFloat = 18
    private let stripTop: CGFloat = 22
    private let thumbHeight: CGFloat = 54
    private let thumbWidth: CGFloat
    private let maxPointsPerFrame: CGFloat = 90

    private let totalFrames: Int
    private let frameRate: Double
    private let scrollView = UIScrollView()
    private let strip = UIView()
    private let ruler = UIView()
    private let playhead = UIView()
    private let playheadKnob = UIView()

    private var pointsPerFrame: CGFloat = 4
    private var didSetInitialZoom = false
    private var lastWidth: CGFloat = 0
    private var shownFrame = 0
    private var lastReportedFrame = -1
    private var isProgrammaticScroll = false
    private var isPinching = false
    private var pinchStartPPF: CGFloat = 1
    private var pinchFrame = 0

    // Thumbnails
    private var tileViews: [Int: UIImageView] = [:]
    private var tileLevel = -1
    private var rulerViews: [Int: UILabel] = [:]
    private var tickViews: [Int: UIView] = [:]
    private var rulerStep = -1
    private let cache = NSCache<NSNumber, UIImage>()
    private var pending = Set<Int>()
    private let exactGenerator: AVAssetImageGenerator
    private let fastGenerator: AVAssetImageGenerator
    private let haptics = UISelectionFeedbackGenerator()

    private var userInteracting: Bool {
        isPinching || scrollView.isTracking || scrollView.isDragging || scrollView.isDecelerating
    }

    init(asset: AVAsset, totalFrames: Int, frameRate: Double, aspect: CGFloat) {
        self.totalFrames = max(1, totalFrames)
        self.frameRate = frameRate > 0 ? frameRate : 30
        let a = aspect.isFinite && aspect > 0 ? aspect : 16.0 / 9.0
        self.thumbWidth = min(max(54 * a, 54 * 0.6), 54 * 1.9)

        exactGenerator = AVAssetImageGenerator(asset: asset)
        exactGenerator.appliesPreferredTrackTransform = true
        exactGenerator.requestedTimeToleranceBefore = .zero
        exactGenerator.requestedTimeToleranceAfter = .zero
        fastGenerator = AVAssetImageGenerator(asset: asset)
        fastGenerator.appliesPreferredTrackTransform = true
        fastGenerator.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
        fastGenerator.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)
        let pixels = CGSize(width: thumbWidth * 3, height: thumbHeight * 3)
        exactGenerator.maximumSize = pixels
        fastGenerator.maximumSize = pixels
        cache.countLimit = 600

        super.init(frame: .zero)
        backgroundColor = .clear

        scrollView.delegate = self
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.alwaysBounceHorizontal = true
        scrollView.alwaysBounceVertical = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.decelerationRate = .normal
        addSubview(scrollView)

        ruler.isUserInteractionEnabled = false
        scrollView.addSubview(ruler)

        strip.backgroundColor = UIColor(white: 0.16, alpha: 1)
        strip.layer.cornerRadius = 6
        strip.clipsToBounds = true
        strip.isUserInteractionEnabled = false
        scrollView.addSubview(strip)

        playhead.backgroundColor = .white
        playhead.layer.cornerRadius = 1.5
        playhead.layer.shadowColor = UIColor.black.cgColor
        playhead.layer.shadowOpacity = 0.6
        playhead.layer.shadowRadius = 2
        playhead.layer.shadowOffset = .zero
        playhead.isUserInteractionEnabled = false
        addSubview(playhead)
        playheadKnob.backgroundColor = .white
        playheadKnob.layer.cornerRadius = 5
        playheadKnob.isUserInteractionEnabled = false
        addSubview(playheadKnob)

        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        addGestureRecognizer(pinch)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // MARK: Layout & zoom

    private var minPointsPerFrame: CGFloat {
        let width = max(bounds.width, 1)
        return min(max(width / CGFloat(totalFrames), 0.002), maxPointsPerFrame)
    }

    private func clampPPF(_ value: CGFloat) -> CGFloat {
        min(max(value, minPointsPerFrame), maxPointsPerFrame)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        scrollView.frame = bounds
        let half = bounds.width / 2
        playhead.frame = CGRect(x: half - 1.5, y: stripTop - 8, width: 3, height: thumbHeight + 16)
        playheadKnob.frame = CGRect(x: half - 5, y: stripTop - 12, width: 10, height: 10)
        guard bounds.width > 0, bounds.width != lastWidth else { return }
        lastWidth = bounds.width
        scrollView.contentInset = UIEdgeInsets(top: 0, left: half, bottom: 0, right: half)
        if !didSetInitialZoom {
            didSetInitialZoom = true
            // Start at about one thumbnail per second, like CapCut.
            pointsPerFrame = thumbWidth / CGFloat(frameRate)
        }
        pointsPerFrame = clampPPF(pointsPerFrame)
        applyZoom(keeping: shownFrame)
    }

    private func applyZoom(keeping frame: Int) {
        let width = CGFloat(totalFrames) * pointsPerFrame
        strip.frame = CGRect(x: 0, y: stripTop, width: width, height: thumbHeight)
        ruler.frame = CGRect(x: 0, y: 0, width: width, height: rulerHeight)
        scrollView.contentSize = CGSize(width: width, height: bounds.height)
        setOffset(for: frame)
        refreshVisible(force: true)
    }

    private func setOffset(for frame: Int) {
        isProgrammaticScroll = true
        let x = (CGFloat(frame) + 0.5) * pointsPerFrame - bounds.width / 2
        scrollView.contentOffset = CGPoint(x: x, y: 0)
        isProgrammaticScroll = false
        refreshVisible(force: false)
    }

    private func frameAtPlayhead(offsetX: CGFloat? = nil) -> Int {
        let x = (offsetX ?? scrollView.contentOffset.x) + bounds.width / 2
        let f = Int(floor(x / pointsPerFrame))
        return min(max(f, 0), totalFrames - 1)
    }

    /// Called by the app when the frame changes for another reason (arrow keys, playback).
    func show(frame: Int) {
        guard !userInteracting, frame != shownFrame || lastReportedFrame != frame else { return }
        shownFrame = frame
        lastReportedFrame = frame
        setOffset(for: frame)
    }

    @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
        switch gesture.state {
        case .began:
            isPinching = true
            pinchStartPPF = pointsPerFrame
            pinchFrame = shownFrame
        case .changed:
            let newValue = clampPPF(pinchStartPPF * gesture.scale)
            guard abs(newValue - pointsPerFrame) > 0.0001 else { return }
            pointsPerFrame = newValue
            applyZoom(keeping: pinchFrame)
        default:
            isPinching = false
        }
    }

    // MARK: Scrolling

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        haptics.prepare()
        onScrubStart()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        refreshVisible(force: false)
        guard !isProgrammaticScroll, !isPinching else { return }
        let frame = frameAtPlayhead()
        guard frame != lastReportedFrame else { return }
        lastReportedFrame = frame
        shownFrame = frame
        if pointsPerFrame >= 6 { haptics.selectionChanged() }
        onScrub(frame)
    }

    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint,
                                   targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        // Always come to rest exactly on a frame.
        let frame = frameAtPlayhead(offsetX: targetContentOffset.pointee.x)
        targetContentOffset.pointee.x = (CGFloat(frame) + 0.5) * pointsPerFrame - bounds.width / 2
    }

    // MARK: Thumbnails & ruler

    /// How many frames one thumbnail covers, rounded to a power of two
    /// so thumbnails stay put while you zoom.
    private var framesPerTile: Int {
        let raw = Double(thumbWidth / pointsPerFrame)
        guard raw > 1 else { return 1 }
        return 1 << Int(ceil(log2(raw)))
    }

    private func representativeFrame(tile: Int, framesPerTile: Int) -> Int {
        min(totalFrames - 1, tile * framesPerTile + framesPerTile / 2)
    }

    private func cacheKey(frame: Int, exact: Bool) -> Int { frame * 2 + (exact ? 1 : 0) }

    private func refreshVisible(force: Bool) {
        guard bounds.width > 0 else { return }
        let fpt = framesPerTile
        if fpt != tileLevel {
            tileViews.values.forEach { $0.removeFromSuperview() }
            tileViews.removeAll()
            tileLevel = fpt
        }
        let tileWidth = CGFloat(fpt) * pointsPerFrame
        let minX = scrollView.contentOffset.x - tileWidth
        let maxX = scrollView.contentOffset.x + bounds.width + tileWidth
        let tileCount = (totalFrames + fpt - 1) / fpt
        let first = max(0, Int(floor(minX / tileWidth)))
        let last = min(tileCount - 1, Int(floor(maxX / tileWidth)))

        for index in Array(tileViews.keys) where index < first || index > last {
            tileViews[index]?.removeFromSuperview()
            tileViews[index] = nil
        }

        var missing: [Int] = []
        let exact = fpt == 1
        if first <= last {
            for index in first...last {
                let view: UIImageView
                if let existing = tileViews[index] {
                    view = existing
                } else {
                    view = UIImageView()
                    view.contentMode = .scaleAspectFill
                    view.clipsToBounds = true
                    view.backgroundColor = UIColor(white: 0.2, alpha: 1)
                    strip.addSubview(view)
                    tileViews[index] = view
                }
                let x = CGFloat(index) * tileWidth
                let width = min(tileWidth, strip.bounds.width - x)
                view.frame = CGRect(x: x, y: 0, width: max(0, width - (tileWidth > 8 ? 0.5 : 0)), height: thumbHeight)
                let rep = representativeFrame(tile: index, framesPerTile: fpt)
                if let image = cache.object(forKey: NSNumber(value: cacheKey(frame: rep, exact: exact))) {
                    if view.image !== image { view.image = image }
                } else {
                    missing.append(rep)
                }
            }
        }
        requestThumbnails(frames: missing, exact: exact)
        refreshRuler()
    }

    private func requestThumbnails(frames: [Int], exact: Bool) {
        if pending.count > 80 {
            exactGenerator.cancelAllCGImageGeneration()
            fastGenerator.cancelAllCGImageGeneration()
            pending.removeAll()
        }
        var times: [NSValue] = []
        for frame in frames {
            let key = cacheKey(frame: frame, exact: exact)
            guard !pending.contains(key) else { continue }
            pending.insert(key)
            times.append(NSValue(time: CMTime(seconds: (Double(frame) + 0.25) / frameRate, preferredTimescale: 600_000)))
        }
        guard !times.isEmpty else { return }
        let fps = frameRate
        let generator = exact ? exactGenerator : fastGenerator
        generator.generateCGImagesAsynchronously(forTimes: times) { [weak self] requested, cgImage, _, result, _ in
            let frame = Int((requested.seconds * fps - 0.25).rounded())
            let key = frame * 2 + (exact ? 1 : 0)
            let image = (result == .succeeded) ? cgImage.map { UIImage(cgImage: $0) } : nil
            Task { @MainActor in
                guard let self else { return }
                self.pending.remove(key)
                if let image {
                    self.cache.setObject(image, forKey: NSNumber(value: key))
                    self.refreshVisible(force: false)
                }
            }
        }
    }

    /// Picks a "nice" spacing for the time labels above the strip.
    private var rulerFrameStep: Int {
        let fps = max(1, Int(frameRate.rounded()))
        let candidates = [1, 2, 5, 10, fps / 2, fps, fps * 2, fps * 5, fps * 10, fps * 15, fps * 30,
                          fps * 60, fps * 120, fps * 300, fps * 600, fps * 1800, fps * 3600]
            .filter { $0 >= 1 }
            .sorted()
        for step in candidates where CGFloat(step) * pointsPerFrame >= 70 { return step }
        return candidates.last ?? fps
    }

    private func rulerText(for frame: Int) -> String {
        let fps = max(1, Int(frameRate.rounded()))
        let seconds = frame / fps
        let within = frame % fps
        let base = String(format: "%d:%02d", seconds / 60, seconds % 60)
        return within == 0 ? base : "\(within)f"
    }

    private func refreshRuler() {
        let step = rulerFrameStep
        if step != rulerStep {
            rulerViews.values.forEach { $0.removeFromSuperview() }
            tickViews.values.forEach { $0.removeFromSuperview() }
            rulerViews.removeAll()
            tickViews.removeAll()
            rulerStep = step
        }
        let spacing = CGFloat(step) * pointsPerFrame
        let minX = scrollView.contentOffset.x - spacing
        let maxX = scrollView.contentOffset.x + bounds.width + spacing
        let first = max(0, Int(floor(minX / spacing)))
        let last = min((totalFrames - 1) / step, Int(floor(maxX / spacing)))

        for index in Array(rulerViews.keys) where index < first || index > last {
            rulerViews[index]?.removeFromSuperview(); rulerViews[index] = nil
            tickViews[index]?.removeFromSuperview(); tickViews[index] = nil
        }
        guard first <= last else { return }
        for index in first...last {
            let frame = index * step
            let label = rulerViews[index] ?? {
                let l = UILabel()
                l.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
                l.textColor = UIColor(white: 1, alpha: 0.55)
                ruler.addSubview(l)
                rulerViews[index] = l
                return l
            }()
            let tick = tickViews[index] ?? {
                let t = UIView()
                t.backgroundColor = UIColor(white: 1, alpha: 0.35)
                ruler.addSubview(t)
                tickViews[index] = t
                return t
            }()
            let x = CGFloat(frame) * pointsPerFrame
            label.text = rulerText(for: frame)
            label.sizeToFit()
            label.frame.origin = CGPoint(x: x + 3, y: 1)
            tick.frame = CGRect(x: x, y: 4, width: 1, height: rulerHeight - 4)
        }
    }
}
