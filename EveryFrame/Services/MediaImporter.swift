import MainFrame
import os
import Photos
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Brings a photo, video or Live Photo from the photo picker into app storage.
///
/// A library item is kept as a reference to Photos where it can be (`PhotoLibraryMedia`),
/// saving the iCloud space and sync a copy would take. That needs read access and iCloud
/// Photos; without them it's copied, using only what the picker hands over.
/// Files are kept exactly as they come; the picker must use `.current` encoding so
/// HEIC and HEVC aren't converted on the way in.
nonisolated enum MediaImporter {
    private static let log = Logger(subsystem: "everyframe", category: "import")

    struct ImportedMedia: Sendable {
        let kind: MediaKind
        let media: StoredMedia
        let displaySize: DisplaySize

        /// When it was taken, from the file's own metadata. Nil if it has none.
        func captureTime() async -> CaptureTime? {
            guard let url = try? MediaStore.url(for: media.mediaPath) else { return nil }
            return switch kind {
            case .video: await MediaInspector.captureTime(ofVideoAt: url)
            case .photo, .livePhoto: MediaInspector.captureTime(ofImageAt: url)
            }
        }
    }

    enum ImportError: LocalizedError {
        case unsupported

        var errorDescription: String? {
            "This item couldn't be imported."
        }
    }

    static func importItem(_ item: PhotosPickerItem) async throws -> ImportedMedia {
        // The picker names the library item (it's given `.shared()`), so it can be
        // referenced like any other.
        if let identifier = item.itemIdentifier, await PhotoLibraryMedia.hasReadAccess(),
           let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject,
           let imported = try await reference(asset) {
            return imported
        }
        let types = item.supportedContentTypes
        let isMovie = types.contains { $0.conforms(to: .movie) } && !types.contains { $0.conforms(to: .image) }

        // The picker doesn't reliably list a Live Photo type, so any image is first tried
        // as a Live Photo. A plain photo fails this and is imported as a still below.
        if !isMovie, let livePhoto = try? await item.loadTransferable(type: PHLivePhoto.self),
           let imported = try await importLivePhoto(livePhoto) {
            return imported
        }

        guard let picked = try await item.loadTransferable(type: PickedFile.self) else {
            throw ImportError.unsupported
        }

        if UTType(filenameExtension: picked.url.pathExtension)?.conforms(to: .movie) == true {
            let size = try await MediaInspector.displaySize(ofVideoAt: picked.url)
            let media = try MediaStore.adoptFile(at: picked.url)
            return ImportedMedia(kind: .video, media: media, displaySize: size)
        } else {
            let size = try MediaInspector.displaySize(ofImageAt: picked.url)
            let media = try MediaStore.adoptFile(at: picked.url)
            return ImportedMedia(kind: .photo, media: media, displaySize: size)
        }
    }

    /// Imports a library asset found by Auto Import. Needs read access to the library.
    /// Always uses the original resources, not edits, so a Live Photo's two halves
    /// still pair and nothing is re-encoded.
    static func importAsset(withIdentifier identifier: String) async throws -> ImportedMedia {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject else {
            throw ImportError.unsupported
        }
        if let imported = try await reference(asset) { return imported }
        let resources = PHAssetResource.assetResources(for: asset)
        if asset.mediaSubtypes.contains(.photoLive),
           let still = resources.first(where: { $0.type == .photo }),
           let movie = resources.first(where: { $0.type == .pairedVideo }) {
            return try await importLivePhoto(still: still, movie: movie)
        }
        if asset.mediaType == .video, let video = resources.first(where: { $0.type == .video }) {
            let url = try await writeToTemporaryFile(video)
            let size = try await MediaInspector.displaySize(ofVideoAt: url)
            return ImportedMedia(kind: .video, media: try MediaStore.adoptFile(at: url), displaySize: size)
        }
        if let still = resources.first(where: { $0.type == .photo }) {
            let url = try await writeToTemporaryFile(still)
            let size = try MediaInspector.displaySize(ofImageAt: url)
            return ImportedMedia(kind: .photo, media: try MediaStore.adoptFile(at: url), displaySize: size)
        }
        throw ImportError.unsupported
    }

    // MARK: - Private

    /// The item as a reference, with its size read from the cached file. Nil when it
    /// can't be referenced, so it's copied instead.
    private static func reference(_ asset: PHAsset) async throws -> ImportedMedia? {
        guard let (kind, media) = try await PhotoLibraryMedia.reference(asset) else { return nil }
        let url = try MediaStore.url(for: media.mediaPath)
        let size = kind == .video
            ? try await MediaInspector.displaySize(ofVideoAt: url)
            : try MediaInspector.displaySize(ofImageAt: url)
        return ImportedMedia(kind: kind, media: media, displaySize: size)
    }

    /// The picker gives a `PHLivePhoto`; its still and paired video are written out
    /// as the original resources, so they keep the identifier that pairs them.
    /// Returns nil when there's no paired video, so the item is imported as a still.
    private static func importLivePhoto(_ livePhoto: PHLivePhoto) async throws -> ImportedMedia? {
        let resources = PHAssetResource.assetResources(for: livePhoto)
        log.info("Live Photo resources: \(resources.map { "\($0.type.rawValue):\($0.uniformTypeIdentifier)" })")
        guard let still = resources.first(where: { $0.type == .photo }),
              let movie = resources.first(where: { $0.type == .pairedVideo })
        else { return nil }
        return try await importLivePhoto(still: still, movie: movie)
    }

    private static func importLivePhoto(still: PHAssetResource, movie: PHAssetResource) async throws -> ImportedMedia {
        let stillURL = try await writeToTemporaryFile(still)
        let movieURL = try await writeToTemporaryFile(movie)

        let size = try MediaInspector.displaySize(ofImageAt: stillURL)
        let media = try MediaStore.adoptLivePhoto(stillAt: stillURL, movieAt: movieURL)
        return ImportedMedia(kind: .livePhoto, media: media, displaySize: size)
    }

    private static func writeToTemporaryFile(_ resource: PHAssetResource) async throws -> URL {
        let fileExtension = UTType(resource.uniformTypeIdentifier)?.preferredFilenameExtension
            ?? (resource.originalFilename as NSString).pathExtension
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(fileExtension)

        let options = PHAssetResourceRequestOptions()
        // Originals may only be in iCloud.
        options.isNetworkAccessAllowed = true
        try await PHAssetResourceManager.default().writeData(for: resource, toFile: url, options: options)
        return url
    }
}

/// A file handed over by the photo picker. The picker deletes its copy once the
/// import closure returns, so it's copied somewhere the app controls first.
private nonisolated struct PickedFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        // Movies first: some items offer both a movie and a poster image.
        FileRepresentation(importedContentType: .movie) { try copy($0.file) }
        FileRepresentation(importedContentType: .image) { try copy($0.file) }
    }

    private static func copy(_ file: URL) throws -> PickedFile {
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(file.pathExtension)
        try FileManager.default.copyItem(at: file, to: destination)
        return PickedFile(url: destination)
    }
}
