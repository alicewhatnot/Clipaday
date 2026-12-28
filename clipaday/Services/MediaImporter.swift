import ClipCore
import os
import Photos
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Brings a photo, video or Live Photo from the photo picker into app storage.
///
/// Uses only what the picker hands over, so no photo library permission is needed.
/// Files are kept exactly as they come; the picker must use `.current` encoding so
/// HEIC and HEVC aren't converted on the way in.
nonisolated enum MediaImporter {
    private static let log = Logger(subsystem: "clipaday", category: "import")

    struct ImportedMedia: Sendable {
        let kind: MediaKind
        let media: StoredMedia
        let displaySize: DisplaySize
    }

    enum ImportError: LocalizedError {
        case unsupported

        var errorDescription: String? {
            "This item couldn't be imported."
        }
    }

    static func importItem(_ item: PhotosPickerItem) async throws -> ImportedMedia {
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

    // MARK: - Private

    /// The picker gives a `PHLivePhoto`; its still and paired video are written out
    /// as the original resources, so they keep the identifier that pairs them.
    /// Returns nil when there's no paired video, so the item is imported as a still.
    private static func importLivePhoto(_ livePhoto: PHLivePhoto) async throws -> ImportedMedia? {
        let resources = PHAssetResource.assetResources(for: livePhoto)
        log.info("Live Photo resources: \(resources.map { "\($0.type.rawValue):\($0.uniformTypeIdentifier)" })")
        guard let still = resources.first(where: { $0.type == .photo }),
              let movie = resources.first(where: { $0.type == .pairedVideo })
        else { return nil }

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
