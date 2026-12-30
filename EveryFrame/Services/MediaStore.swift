import Foundation
import os
import Synchronization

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
///
/// With iCloud available, files live in the app's iCloud Drive container, so iOS backs
/// them up and syncs them to the user's other devices, and they survive deleting the app.
/// Otherwise they're kept in Application Support. Paths are relative and the same in
/// both, so entries never need to know which.
nonisolated enum MediaStore {
    static let iCloudContainer = "iCloud.me.gillbanks.everyframe"
    private static let mediaFolder = "Media"
    private static let log = Logger(subsystem: "everyframe", category: "sync")
    /// The iCloud container's root, once `prepareCloud` has found it and moved local files in.
    private static let cloudRoot = Mutex<URL?>(nil)

    /// Whether files are being kept in iCloud.
    static var isUsingCloud: Bool { cloudRoot.withLock { $0 } != nil }

    /// Finds the iCloud container and moves any files kept locally into it. Call once at
    /// launch. Off the main thread: finding the container can block, and Apple asks that
    /// files aren't moved into iCloud from the main thread.
    @concurrent
    static func prepareCloud() async {
        guard !isUsingCloud,
              let root = FileManager.default.url(forUbiquityContainerIdentifier: iCloudContainer) else { return }
        let fileManager = FileManager.default
        do {
            // Clips, and the song and Opening or Ending copies export settings use, so
            // settings synced to another device find their files there.
            var moved = 0
            for folderName in [mediaFolder] + syncedFolders {
                let cloudFolder = root.appendingPathComponent(folderName, isDirectory: true)
                try fileManager.createDirectory(at: cloudFolder, withIntermediateDirectories: true)
                let localFolder = try localBaseURL().appendingPathComponent(folderName, isDirectory: true)
                let names = (try? fileManager.contentsOfDirectory(atPath: localFolder.path)) ?? []
                for name in names {
                    let destination = cloudFolder.appendingPathComponent(name)
                    guard !fileManager.fileExists(atPath: destination.path) else { continue }
                    try fileManager.setUbiquitous(true, itemAt: localFolder.appendingPathComponent(name), destinationURL: destination)
                    moved += 1
                }
            }
            if moved > 0 { log.info("Moved \(moved) files into iCloud") }
            // Only now, so nothing looks in iCloud for a file that's still local.
            cloudRoot.withLock { $0 = root }
        } catch {
            // Keep using local storage; nothing has been lost.
            log.error("Couldn't move media into iCloud: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Makes sure files are on this device before they're read. A file synced from another
    /// device, or evicted to save space, may only be in iCloud. Waits up to two minutes.
    /// A clip kept as a reference to the photo library is fetched from Photos instead.
    static func download(_ urls: [URL]) async {
        for url in urls where isLibraryCache(url) && !ExportCache.use(url) {
            _ = await PhotoLibraryMedia.restore(url)
        }
        for url in urls where isUsingCloud && !isLibraryCache(url) {
            if isDownloaded(url) { continue }
            try? FileManager.default.startDownloadingUbiquitousItem(at: url)
            for _ in 0..<240 {
                try? await Task.sleep(for: .milliseconds(500))
                if Task.isCancelled || isDownloaded(url) { break }
            }
        }
    }

    static func saveLivePhoto(_ capture: CapturedLivePhoto) throws -> StoredMedia {
        let name = UUID().uuidString
        let stillPath = try newPath(name: name, fileExtension: "heic")
        let moviePath = try newPath(name: name, fileExtension: "mov")

        // Written byte-for-byte: re-encoding either file would break the Live Photo pairing.
        try capture.stillData.write(to: url(for: stillPath), options: .atomic)
        try FileManager.default.moveItem(at: capture.movieURL, to: url(for: moviePath))
        return StoredMedia(mediaPath: stillPath, pairedVideoPath: moviePath)
    }

    /// Writes an in-app photo exactly as the camera produced it.
    static func savePhoto(_ capture: CapturedPhoto) throws -> StoredMedia {
        let path = try newPath(name: UUID().uuidString, fileExtension: capture.fileExtension)
        try capture.data.write(to: url(for: path), options: .atomic)
        return StoredMedia(mediaPath: path)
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

    /// A reference to the photo library (`Library/…`) is in the local cache, never synced.
    static func url(for relativePath: String) throws -> URL {
        if PhotoLibraryMedia.isReference(relativePath) {
            return try PhotoLibraryMedia.cacheFolder()
                .appendingPathComponent(String(relativePath.dropFirst(PhotoLibraryMedia.folder.count + 1)))
        }
        return try baseURL().appendingPathComponent(relativePath)
    }

    private static func isLibraryCache(_ url: URL) -> Bool {
        guard let folder = try? PhotoLibraryMedia.cacheFolder() else { return false }
        return url.deletingLastPathComponent().standardizedFileURL.path == folder.standardizedFileURL.path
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

    /// Folders beside Media that sync with it: copies of songs and of Opening and Ending
    /// media, used by the synced export settings.
    static let syncedFolders = ["Music", "Bookends"]

    /// One of `syncedFolders`: in iCloud Drive when it's in use, otherwise Application Support.
    static func syncedFolder(_ name: String) throws -> URL {
        let folder = try baseURL().appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Whether a file exists here or in iCloud, downloaded or not. Settings synced from
    /// another device can name a file that hasn't arrived yet: it isn't missing.
    static func exists(_ url: URL) -> Bool {
        if FileManager.default.fileExists(atPath: url.path) { return true }
        guard isUsingCloud else { return false }
        // Not yet downloaded: iCloud keeps a placeholder beside it.
        let placeholder = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).icloud")
        if FileManager.default.fileExists(atPath: placeholder.path) { return true }
        var url = url
        url.removeAllCachedResourceValues()
        return (try? url.resourceValues(forKeys: [.isUbiquitousItemKey]))?.isUbiquitousItem == true
    }

    /// Removes copies in `folder` that the export settings no longer use, once they're a
    /// week old. The folder is shared with the user's other devices, whose settings may
    /// not have arrived here yet: a copy just added on one of them mustn't be cleared.
    static func removeUnused(in folder: URL, keeping: Set<String>) {
        let weekAgo = Date.now.addingTimeInterval(-7 * 24 * 60 * 60)
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.contentModificationDateKey], options: .skipsHiddenFiles
        ) else { return }
        for file in files where !keeping.contains(file.lastPathComponent) {
            let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if modified < weekAgo { try? FileManager.default.removeItem(at: file) }
        }
    }

    /// Whether a file can be read now without waiting for iCloud.
    static func isOnDevice(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path) && isDownloaded(url)
    }

    private static func isDownloaded(_ url: URL) -> Bool {
        var url = url
        url.removeAllCachedResourceValues()
        guard let values = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]),
              values.isUbiquitousItem == true
        else { return true }
        return values.ubiquitousItemDownloadingStatus == .current
    }

    private static func baseURL() throws -> URL {
        try cloudRoot.withLock { $0 } ?? localBaseURL()
    }

    /// Found (and created) once: it's read for every clip on every redraw of the export
    /// screen, and Application Support isn't removed while the app runs.
    private static func localBaseURL() throws -> URL {
        if let url = localBase { return url }
        throw CocoaError(.fileNoSuchFile)
    }

    private static let localBase: URL? = try? FileManager.default.url(
        for: .applicationSupportDirectory,
        in: .userDomainMask,
        appropriateFor: nil,
        create: true
    )
}
