import AVFoundation
import CoreLocation
import ImageIO
import Photos
import UniformTypeIdentifiers

enum FrameSaverError: LocalizedError {
    case noPermission
    case encodingFailed

    var errorDescription: String? {
        switch self {
        case .noPermission:
            return "Frame Stepper isn't allowed to add photos. Turn it on in Settings › Privacy & Security › Photos."
        case .encodingFailed:
            return "Couldn't create the picture."
        }
    }
}

enum FrameSaver {
    /// Grabs the exact frame at `time` at the video's full original resolution
    /// and saves it to Photos as a lossless PNG.
    static func save(asset: AVAsset,
                     at time: CMTime,
                     rotationDegrees: Double = 0,
                     fileName: String,
                     creationDate: Date?,
                     location: CLLocation?) async throws {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true   // correct rotation
        generator.requestedTimeToleranceBefore = .zero    // exactly this frame,
        generator.requestedTimeToleranceAfter = .zero     // never a neighbour
        generator.maximumSize = .zero                     // full original size

        let (frame, _) = try await generator.image(at: time)
        let image = try rotated(frame, degrees: rotationDegrees)
        let data = try pngData(from: image)

        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw FrameSaverError.noPermission
        }

        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            let options = PHAssetResourceCreationOptions()
            options.originalFilename = fileName
            request.addResource(with: .photo, data: data, options: options)
            if let creationDate { request.creationDate = creationDate }
            if let location { request.location = location }
        }
    }

    /// Size of the box that exactly holds a w×h picture turned by `degrees`.
    static func rotatedBounds(width: Double, height: Double, degrees: Double) -> (Int, Int) {
        let r = degrees * .pi / 180
        let c = abs(cos(r)), s = abs(sin(r))
        let w = width * c + height * s
        let h = width * s + height * c
        // Small tolerance so 90° turns don't gain a stray pixel.
        return (Int((w - 0.01).rounded(.up)), Int((h - 0.01).rounded(.up)))
    }

    /// Turns the full-resolution frame. The frame keeps its original pixel size
    /// (nothing is shrunk); the canvas just grows and the empty corners are black.
    private static func rotated(_ image: CGImage, degrees: Double) throws -> CGImage {
        guard abs(degrees.truncatingRemainder(dividingBy: 360)) > 0.0001 else { return image }
        let w = Double(image.width), h = Double(image.height)
        let (outW, outH) = rotatedBounds(width: w, height: h, degrees: degrees)

        var colorSpace = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        if colorSpace.model != .rgb { colorSpace = CGColorSpace(name: CGColorSpace.sRGB)! }
        let wide = image.bitsPerComponent > 8
        let bitmapInfo = wide
            ? CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue
            : CGImageAlphaInfo.noneSkipLast.rawValue
        guard let context = CGContext(data: nil, width: outW, height: outH,
                                      bitsPerComponent: wide ? 16 : 8, bytesPerRow: 0,
                                      space: colorSpace, bitmapInfo: bitmapInfo)
            ?? CGContext(data: nil, width: outW, height: outH, bitsPerComponent: 8, bytesPerRow: 0,
                         space: CGColorSpace(name: CGColorSpace.sRGB)!,
                         bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw FrameSaverError.encodingFailed }

        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: outW, height: outH))
        context.interpolationQuality = .high
        context.setShouldAntialias(true)
        context.translateBy(x: CGFloat(outW) / 2, y: CGFloat(outH) / 2)
        // Positive degrees = clockwise on screen; this bitmap's y axis points up.
        context.rotate(by: -CGFloat(degrees * .pi / 180))
        context.draw(image, in: CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
        guard let result = context.makeImage() else { throw FrameSaverError.encodingFailed }
        return result
    }

    private static func pngData(from image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data as CFMutableData, UTType.png.identifier as CFString, 1, nil
        ) else { throw FrameSaverError.encodingFailed }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw FrameSaverError.encodingFailed }
        return data as Data
    }
}
