import Foundation

/// Where an entry's files are, relative to Application Support, because the app
/// container's absolute path can change between launches and updates.
nonisolated struct StoredMedia: Equatable, Sendable {
    /// The still for photos and Live Photos, or the movie for videos.
    var mediaPath: String
    /// A Live Photo's paired movie.
    var pairedVideoPath: String?
}

/// Reads and writes media files. In-app captures live here, not in the camera roll,
/// until the user chooses to export them. Files are stored exactly as received:
/// never re-encoded, rotated or cropped.
nonisolated enum MediaStore {
    private static let mediaFolder = "Media"

    static func saveLivePhoto(_ capture: CapturedLivePhoto) throws -> StoredMedia {
        let name = UUID().uuidString
        let stillPath = try newPath(name: name, fileExtension: "heic")
        let moviePath = try newPath(name: name, fileExtension: "mov")

        // Written byte-for-byte: re-encoding either file would break the Live Photo pairing.
        try capture.stillData.write(to: url(for: stillPath), options: .atomic)
        try FileManager.default.moveItem(at: capture.movieURL, to: url(for: moviePath))
        return StoredMedia(mediaPath: stillPath, pairedVideoPath: moviePath)
    }

    /// Takes ownership of a temporary file, such as one handed over by the photo picker.
    static func adoptFile(at temporaryURL: URL) throws -> StoredMedia {
        StoredMedia(mediaPath: try adopt(temporaryURL, name: UUID().uuidString))
    }

    /// Takes ownership of both halves of an imported Live Photo, keeping a shared base name.
    static func adoptLivePhoto(stillAt stillURL: URL, movieAt movieURL: URL) throws -> StoredMedia {
        let name = UUID().uuidString
        return StoredMedia(
            mediaPath: try adopt(stillURL, name: name),
            pairedVideoPath: try adopt(movieURL, name: name)
        )
    }

    /// Removes an entry's files. Only call once the user has confirmed, and after the
    /// entry no longer points at them. A file that's already gone isn't an error.
    static func deleteFiles(_ media: StoredMedia) {
        for path in [media.mediaPath, media.pairedVideoPath].compactMap({ $0 }) where !path.isEmpty {
            guard let url = try? url(for: path) else { continue }
            try? FileManager.default.removeItem(at: url)
        }
    }

    static func url(for relativePath: String) throws -> URL {
        try baseURL().appendingPathComponent(relativePath)
    }

    // MARK: - Private

    private static func adopt(_ temporaryURL: URL, name: String) throws -> String {
        let path = try newPath(name: name, fileExtension: temporaryURL.pathExtension.lowercased())
        try FileManager.default.moveItem(at: temporaryURL, to: url(for: path))
        return path
    }

    private static func newPath(name: String, fileExtension: String) throws -> String {
        let folder = try baseURL().appendingPathComponent(mediaFolder, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return fileExtension.isEmpty ? "\(mediaFolder)/\(name)" : "\(mediaFolder)/\(name).\(fileExtension)"
    }

    private static func baseURL() throws -> URL {
        try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
    }
}
