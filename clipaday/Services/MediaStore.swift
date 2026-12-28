import Foundation

/// A Live Photo held in app storage. Paths are relative to Application Support,
/// because the app container's absolute path can change between launches and updates.
nonisolated struct StoredLivePhoto: Codable, Equatable, Sendable {
    var stillPath: String
    var moviePath: String
    var capturedAt: Date
    /// Set once the Live Photo has been saved to the camera roll.
    var exportedAt: Date?
}

/// Reads and writes media files. In-app captures live here, not in the camera roll,
/// until the user chooses to export them.
nonisolated enum MediaStore {
    private static let mediaFolder = "Media"

    static func saveLivePhoto(_ capture: CapturedLivePhoto, capturedAt: Date = .now) throws -> StoredLivePhoto {
        let fileManager = FileManager.default
        let folder = try baseURL().appendingPathComponent(mediaFolder, isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)

        // Same base name for both halves makes the pair easy to spot on disk.
        let name = UUID().uuidString
        let stillPath = "\(mediaFolder)/\(name).heic"
        let moviePath = "\(mediaFolder)/\(name).mov"

        // Written byte-for-byte: re-encoding either file would break the Live Photo pairing.
        try capture.stillData.write(to: try url(for: stillPath), options: .atomic)
        try fileManager.moveItem(at: capture.movieURL, to: try url(for: moviePath))

        return StoredLivePhoto(stillPath: stillPath, moviePath: moviePath, capturedAt: capturedAt)
    }

    static func url(for relativePath: String) throws -> URL {
        try baseURL().appendingPathComponent(relativePath)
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

/// Remembers the prototype's most recent capture between launches.
/// Phase 0 replaces this with SwiftData entries, one per day.
nonisolated enum PrototypeStore {
    private static let key = "prototype.lastLivePhoto"

    static func load() -> StoredLivePhoto? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(StoredLivePhoto.self, from: data)
    }

    static func save(_ livePhoto: StoredLivePhoto) {
        if let data = try? JSONEncoder().encode(livePhoto) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}
