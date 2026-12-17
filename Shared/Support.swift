import Foundation

/// What happens to the date/location of a saved frame.
enum MetadataMode: String, CaseIterable, Identifiable {
    case keep
    case wipe

    var id: String { rawValue }

    var title: String {
        switch self {
        case .keep: return "Keep metadata"
        case .wipe: return "Wipe metadata"
        }
    }

    var detail: String {
        switch self {
        case .keep:
            return "The saved picture gets the video's original date (and its location, if it has one), so it lands next to the video in your gallery."
        case .wipe:
            return "The saved picture gets no date or location from the video. It lands at the end of your gallery, like a brand-new picture."
        }
    }
}

enum AppSettings {
    /// Shared between the app and the share menu extension when the build allows it.
    /// If it isn't available, each one simply keeps its own copy of the setting.
    static let appGroupID = "group.com.starchip942.framestepper"
    static let defaults: UserDefaults = UserDefaults(suiteName: appGroupID) ?? .standard
    static let metadataModeKey = "metadataMode"

    static var metadataMode: MetadataMode {
        MetadataMode(rawValue: defaults.string(forKey: metadataModeKey) ?? "") ?? .keep
    }
}

/// A video that is open in the viewer.
struct VideoSource: Identifiable, Equatable {
    let id = UUID()
    let url: URL
    /// Fallback date (from the file itself) if the video has no date inside it.
    let fileDate: Date?
    /// True when we made a private copy that should be deleted when the viewer closes.
    let ownsFile: Bool
    /// True when we must call stopAccessingSecurityScopedResource when done.
    let securityScoped: Bool

    var displayName: String { url.deletingPathExtension().lastPathComponent }
}

/// Private temporary copies of shared videos.
enum TempStore {
    static var root: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("OpenVideos", isDirectory: true)
    }

    /// Brings a file into our own folder. Uses a hard link when possible so even
    /// huge videos open instantly; falls back to a normal copy.
    static func importFile(at source: URL) throws -> URL {
        let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = source.lastPathComponent.isEmpty ? "video.mov" : source.lastPathComponent
        let destination = folder.appendingPathComponent(name)
        do {
            try FileManager.default.linkItem(at: source, to: destination)
        } catch {
            try FileManager.default.copyItem(at: source, to: destination)
        }
        return destination
    }

    static func remove(_ url: URL) {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    static func removeAll() {
        try? FileManager.default.removeItem(at: root)
    }
}

struct Toast: Identifiable, Equatable {
    let id = UUID()
    let message: String
    let isError: Bool
}

func formatTimecode(_ seconds: Double) -> String {
    let total = max(0, seconds.isFinite ? seconds : 0)
    let hours = Int(total) / 3600
    let minutes = (Int(total) % 3600) / 60
    let secs = total - Double(hours * 3600 + minutes * 60)
    if hours > 0 {
        return String(format: "%d:%02d:%06.3f", hours, minutes, secs)
    }
    return String(format: "%02d:%06.3f", minutes, secs)
}
