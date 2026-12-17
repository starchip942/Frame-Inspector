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
                     fileName: String,
                     creationDate: Date?,
                     location: CLLocation?) async throws {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true   // correct rotation
        generator.requestedTimeToleranceBefore = .zero    // exactly this frame,
        generator.requestedTimeToleranceAfter = .zero     // never a neighbour
        generator.maximumSize = .zero                     // full original size

        let (image, _) = try await generator.image(at: time)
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
