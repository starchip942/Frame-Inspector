import AVFoundation
import Combine
import CoreLocation
import Foundation

@MainActor
final class VideoModel: ObservableObject {
    enum LoadState: Equatable {
        case loading
        case ready
        case failed(String)
    }

    let source: VideoSource
    let asset: AVURLAsset
    let player = AVPlayer()

    @Published private(set) var state: LoadState = .loading
    @Published private(set) var currentFrame: Int = 0
    @Published private(set) var isPlaying = false
    @Published private(set) var isSaving = false
    @Published var toast: Toast?
    /// Clockwise rotation in degrees, in 15° steps.
    @Published private(set) var rotationDegrees: Double = 0

    private(set) var frameRate: Double = 30
    private(set) var totalFrames: Int = 1
    private(set) var durationSeconds: Double = 0
    private(set) var displaySize = CGSize(width: 1920, height: 1080)
    private(set) var originalDate: Date?
    private(set) var originalLocation: CLLocation?

    private var timeObserver: Any?
    private var statusObservation: NSKeyValueObservation?
    private var isSeeking = false
    private var pendingSeek: CMTime?
    private var isClosed = false

    init(source: VideoSource) {
        self.source = source
        self.asset = AVURLAsset(url: source.url,
                                options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        player.actionAtItemEnd = .pause
        player.preventsDisplaySleepDuringVideoPlayback = true
        Task { await load() }
    }

    // MARK: Loading

    private func load() async {
        do {
            guard let track = try await asset.loadTracks(withMediaType: .video).first else {
                state = .failed("This file has no video in it.")
                return
            }
            let (natural, transform, fps) = try await track.load(.naturalSize, .preferredTransform, .nominalFrameRate)
            let duration = try await asset.load(.duration)

            let rotated = CGRect(origin: .zero, size: natural).applying(transform)
            displaySize = CGSize(width: abs(rotated.width), height: abs(rotated.height))
            frameRate = fps > 0 ? Double(fps) : 30
            durationSeconds = duration.seconds.isFinite ? max(0, duration.seconds) : 0
            totalFrames = max(1, Int((durationSeconds * frameRate).rounded()))

            originalDate = await Self.loadCreationDate(from: asset) ?? source.fileDate
            originalLocation = await Self.loadLocation(from: asset)

            guard !isClosed else { return }
            player.replaceCurrentItem(with: AVPlayerItem(asset: asset))
            addObservers()
            state = .ready
        } catch {
            state = .failed("Couldn't open this video. \(error.localizedDescription)")
        }
    }

    private func addObservers() {
        let interval = CMTime(seconds: 1.0 / frameRate, preferredTimescale: 60000)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.updateFrame(from: time) }
        }
        statusObservation = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] player, _ in
            let playing = player.timeControlStatus != .paused
            Task { @MainActor in self?.isPlaying = playing }
        }
    }

    private func updateFrame(from time: CMTime) {
        guard time.isNumeric, !isSeeking else { return }
        let frame = Int((max(0, time.seconds) * frameRate).rounded())
        currentFrame = min(totalFrames - 1, max(0, frame))
    }

    private func refreshFrameSoon() {
        updateFrame(from: player.currentTime())
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
            guard let self else { return }
            self.updateFrame(from: self.player.currentTime())
        }
    }

    // MARK: Controls

    /// Moves exactly `count` frames (negative = backwards).
    func step(_ count: Int) {
        guard state == .ready, let item = player.currentItem, count != 0 else { return }
        player.pause()
        let target = currentFrame + count
        if target < 0 || target > totalFrames - 1 {
            seek(toFrame: target)   // clamps to first / last frame
            return
        }
        let canStep = count > 0 ? item.canStepForward : item.canStepBackward
        if canStep && !isSeeking && pendingSeek == nil {
            item.step(byCount: count)
            refreshFrameSoon()
        } else {
            seek(toFrame: target)
        }
    }

    func seek(toFrame frame: Int) {
        guard state == .ready else { return }
        let f = min(max(frame, 0), totalFrames - 1)
        currentFrame = f
        // Aim a little inside the frame so rounding can never land on its neighbour.
        var seconds = (Double(f) + 0.25) / frameRate
        if durationSeconds > 0 { seconds = min(seconds, max(0, durationSeconds - 0.0005)) }
        player.pause()
        pendingSeek = CMTime(seconds: seconds, preferredTimescale: 600_000)
        if !isSeeking { runPendingSeek() }
    }

    private func runPendingSeek() {
        guard let time = pendingSeek else { return }
        pendingSeek = nil
        isSeeking = true
        player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.isSeeking = false
                if self.pendingSeek != nil {
                    self.runPendingSeek()
                } else {
                    self.updateFrame(from: self.player.currentTime())
                }
            }
        }
    }

    func rotate(by degrees: Double) {
        var value = (rotationDegrees + degrees).truncatingRemainder(dividingBy: 360)
        if value > 180 { value -= 360 }
        if value <= -180 { value += 360 }
        rotationDegrees = value
    }

    func resetRotation() { rotationDegrees = 0 }

    func pause() {
        player.pause()
    }

    func togglePlay() {
        guard state == .ready else { return }
        if player.timeControlStatus == .paused {
            if currentFrame >= totalFrames - 1 {
                player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                    Task { @MainActor in self?.player.play() }
                }
            } else {
                player.play()
            }
        } else {
            player.pause()
        }
    }

    /// One-click save of the frame on screen, always at the original quality.
    func saveCurrentFrame() {
        guard state == .ready, !isSaving else { return }
        player.pause()
        let time = player.currentTime()
        let frameNumber = currentFrame + 1
        let mode = AppSettings.metadataMode
        let rotation = rotationDegrees

        let creationDate: Date?
        let location: CLLocation?
        let fileName: String
        switch mode {
        case .keep:
            // Original date + how far into the video this frame is,
            // so several frames from one video stay in order.
            creationDate = originalDate.map { $0.addingTimeInterval(max(0, time.seconds)) }
            location = originalLocation
            fileName = "\(source.displayName)_frame\(frameNumber).png"
        case .wipe:
            creationDate = nil
            location = nil
            fileName = "Frame_\(Int(Date().timeIntervalSince1970)).png"
        }

        isSaving = true
        let asset = self.asset
        Task {
            do {
                try await FrameSaver.save(asset: asset, at: time, rotationDegrees: rotation, fileName: fileName,
                                          creationDate: creationDate, location: location)
                if mode == .keep && creationDate == nil {
                    toast = Toast(message: "Saved frame \(frameNumber) (video had no date)", isError: false)
                } else {
                    toast = Toast(message: "Saved frame \(frameNumber) to Photos", isError: false)
                }
            } catch {
                toast = Toast(message: error.localizedDescription, isError: true)
            }
            isSaving = false
        }
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        player.pause()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        statusObservation = nil
        player.replaceCurrentItem(with: nil)
        if source.securityScoped { source.url.stopAccessingSecurityScopedResource() }
        if source.ownsFile { TempStore.remove(source.url) }
    }

    // MARK: Metadata

    private static func loadCreationDate(from asset: AVAsset) async -> Date? {
        // The QuickTime "capture date" is the most accurate one, so try it first.
        if let metadata = try? await asset.load(.metadata) {
            let items = AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: .quickTimeMetadataCreationDate)
            for item in items {
                if let date = try? await item.load(.dateValue) { return date }
                if let text = try? await item.load(.stringValue), let date = parseDate(text) { return date }
            }
        }
        if let item = try? await asset.load(.creationDate) {
            if let date = try? await item.load(.dateValue) { return date }
            if let text = try? await item.load(.stringValue), let date = parseDate(text) { return date }
        }
        return nil
    }

    private static func parseDate(_ text: String) -> Date? {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        if let date = iso.date(from: text) { return date }
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: text) { return date }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for format in ["yyyy-MM-dd'T'HH:mm:ssZ", "yyyy-MM-dd'T'HH:mm:ss.SSSZ", "yyyy-MM-dd HH:mm:ss Z"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: text) { return date }
        }
        return nil
    }

    private static func loadLocation(from asset: AVAsset) async -> CLLocation? {
        guard let metadata = try? await asset.load(.metadata) else { return nil }
        let identifiers: [AVMetadataIdentifier] = [.quickTimeMetadataLocationISO6709, .commonIdentifierLocation]
        for identifier in identifiers {
            for item in AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: identifier) {
                if let text = try? await item.load(.stringValue), let location = parseISO6709(text) {
                    return location
                }
            }
        }
        return nil
    }

    /// Reads strings like "+37.3349-122.0090+010.000/".
    private static func parseISO6709(_ text: String) -> CLLocation? {
        let pattern = #"([+-]\d+(?:\.\d+)?)([+-]\d+(?:\.\d+)?)([+-]\d+(?:\.\d+)?)?"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
        else { return nil }

        func number(_ index: Int) -> Double? {
            let range = match.range(at: index)
            guard range.location != NSNotFound, let swiftRange = Range(range, in: text) else { return nil }
            return Double(text[swiftRange])
        }
        guard let latitude = number(1), let longitude = number(2),
              abs(latitude) <= 90, abs(longitude) <= 180 else { return nil }
        return CLLocation(coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
                          altitude: number(3) ?? 0,
                          horizontalAccuracy: 0,
                          verticalAccuracy: 0,
                          timestamp: Date())
    }
}
