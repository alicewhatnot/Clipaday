import MainFrame
import Foundation
import os
import Photos
import UIKit
import UniformTypeIdentifiers

/// Clips imported from the photo library are kept as references to the library's own
/// items rather than copies, so they don't take up iCloud space twice or have to sync.
///
/// A reference is an ordinary media path into a local cache (`Library/…` in Caches, never
/// synced), whose file name carries the item's cross-device ID from Photos
/// (`PHCloudIdentifier`), the part of it the file holds and its type. Everything that
/// reads media keeps working on files: `MediaStore.download` fetches a missing cache file
/// back from Photos, on this device or another one with iCloud Photos, just as it fetches
/// a synced file from iCloud Drive.
///
/// Without a cross-device ID (iCloud Photos off) or read access to the library, imports
/// fall back to copying, as before.
nonisolated enum PhotoLibraryMedia {
    static let folder = "Library"
    private static let log = Logger(subsystem: "everyframe", category: "import")

    typealias Part = LibraryReferenceName.Part

    /// The local cache the reference files live in. In Caches: iOS may clear it when space
    /// is low, and the files are fetched again from Photos when next needed.
    ///
    /// Only the path: it's looked up for every clip on every redraw of the export screen,
    /// so it's worked out once and never touches the disk. Writing a file makes sure the
    /// folder exists (iOS may have removed it with the rest of Caches).
    static func cacheFolder() throws -> URL {
        guard let folder = cacheFolderURL else { throw CocoaError(.fileNoSuchFile) }
        return folder
    }

    private static let cacheFolderURL: URL? = FileManager.default
        .urls(for: .cachesDirectory, in: .userDomainMask).first?
        .appendingPathComponent(folder, isDirectory: true)

    static func isReference(_ path: String) -> Bool { path.hasPrefix(folder + "/") }

    /// A reference whose item Photos couldn't give back.
    struct UnreachableError: LocalizedError {
        var errorDescription: String? {
            String(localized: "This clip is in your photo library, but it can't be reached. Check that the app can see your photos (Settings > Privacy & Security > Photos) and that iCloud Photos is on. If the photo was deleted, it may be in Recently Deleted.")
        }
    }

    // MARK: - Importing

    /// The item as references, with its files written to the cache so the importer can
    /// read their metadata. Nil when it can't be referenced (no cross-device ID), so the
    /// caller copies it instead.
    static func reference(_ asset: PHAsset) async throws -> (kind: MediaKind, media: StoredMedia)? {
        guard let id = referenceID(forLocalIdentifier: asset.localIdentifier) else { return nil }
        let resources = PHAssetResource.assetResources(for: asset)
        if asset.mediaSubtypes.contains(.photoLive),
           let still = resources.first(where: { $0.type == .photo }),
           let movie = resources.first(where: { $0.type == .pairedVideo }) {
            let stillPath = path(id: id, part: .still, resource: still)
            let moviePath = path(id: id, part: .movie, resource: movie)
            try await write(still, to: MediaStore.url(for: stillPath))
            try await write(movie, to: MediaStore.url(for: moviePath))
            return (.livePhoto, StoredMedia(mediaPath: stillPath, pairedVideoPath: moviePath))
        }
        if asset.mediaType == .video, let video = resources.first(where: { $0.type == .video }) {
            let videoPath = path(id: id, part: .video, resource: video)
            try await write(video, to: MediaStore.url(for: videoPath))
            return (.video, StoredMedia(mediaPath: videoPath))
        }
        if let still = resources.first(where: { $0.type == .photo }) {
            let stillPath = path(id: id, part: .still, resource: still)
            try await write(still, to: MediaStore.url(for: stillPath))
            return (.photo, StoredMedia(mediaPath: stillPath))
        }
        return nil
    }

    // MARK: - Fetching again

    /// Writes a missing reference file from Photos. False when the item can't be reached:
    /// no access, iCloud Photos off on this device, or deleted from the library.
    static func restore(_ url: URL) async -> Bool {
        guard await hasReadAccess(),
              let (id, part) = parse(url.lastPathComponent),
              let asset = asset(forReferenceID: id) else { return false }
        let resources = PHAssetResource.assetResources(for: asset)
        let type: PHAssetResourceType = switch part {
        case .still: .photo
        case .movie: .pairedVideo
        case .video: .video
        }
        guard let resource = resources.first(where: { $0.type == type }) else { return false }
        do {
            try await write(resource, to: url)
            return true
        } catch {
            log.error("Couldn't fetch a clip from Photos: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// The library's own thumbnail for a reference, without fetching the original.
    @MainActor
    static func thumbnail(forPath path: String, maxPixelSize: CGFloat) async -> UIImage? {
        guard await hasReadAccess(),
              let (id, _) = parse((path as NSString).lastPathComponent),
              let asset = asset(forReferenceID: id) else { return nil }
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        return await withCheckedContinuation { continuation in
            PHImageManager.default().requestImage(
                for: asset, targetSize: CGSize(width: maxPixelSize, height: maxPixelSize),
                contentMode: .aspectFill, options: options
            ) { image, _ in
                continuation.resume(returning: image)
            }
        }
    }

    /// Read access, asking once if the user hasn't been asked. Limited access counts: the
    /// shared items are reachable.
    static func hasReadAccess() async -> Bool {
        var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .notDetermined {
            status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        }
        return status == .authorized || status == .limited
    }

    // MARK: - IDs and names

    /// "c" and the cross-device ID; in Debug with `-localReferences YES`, "l" and the local
    /// ID, so references can be tried in the simulator, which has no iCloud Photos.
    private static func referenceID(forLocalIdentifier local: String) -> String? {
        let mapping = PHPhotoLibrary.shared().cloudIdentifierMappings(forLocalIdentifiers: [local])[local]
        if case .success(let cloud) = mapping { return "c" + cloud.stringValue }
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "localReferences") { return "l" + local }
        #endif
        return nil
    }

    private static func asset(forReferenceID id: String) -> PHAsset? {
        let local: String?
        switch id.first {
        case "c":
            let cloud = PHCloudIdentifier(stringValue: String(id.dropFirst()))
            if case .success(let identifier) = PHPhotoLibrary.shared().localIdentifierMappings(for: [cloud])[cloud] {
                local = identifier
            } else {
                local = nil
            }
        case "l": local = String(id.dropFirst())
        default: local = nil
        }
        guard let local else { return nil }
        return PHAsset.fetchAssets(withLocalIdentifiers: [local], options: nil).firstObject
    }

    /// `Library/<name>`, the name holding everything needed to fetch it again.
    private static func path(id: String, part: Part, resource: PHAssetResource) -> String {
        let fileExtension = UTType(resource.uniformTypeIdentifier)?.preferredFilenameExtension
            ?? (resource.originalFilename as NSString).pathExtension
        return "\(folder)/" + LibraryReferenceName(id: id, part: part, fileExtension: fileExtension).fileName
    }

    private static func parse(_ name: String) -> (id: String, part: Part)? {
        LibraryReferenceName(fileName: name).map { ($0.id, $0.part) }
    }

    /// The original resource, byte for byte, so a Live Photo's halves still pair.
    private static func write(_ resource: PHAssetResource, to url: URL) async throws {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let options = PHAssetResourceRequestOptions()
        // Originals may only be in iCloud Photos.
        options.isNetworkAccessAllowed = true
        try await PHAssetResourceManager.default().writeData(for: resource, toFile: temporary, options: options)
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: temporary, to: url)
    }
}
