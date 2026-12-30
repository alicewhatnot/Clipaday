import AVFoundation
import ClipCore
import os

/// The app's copies of songs the user adds to exports. Kept on this device in Application
/// Support: songs are the user's own files, and aren't synced or backed up like clips.
nonisolated enum MusicLibrary {
    enum ImportError: LocalizedError {
        case protected
        case unreadable
        case noSound

        var errorDescription: String? {
            switch self {
            case .protected: "This song is copy-protected, so it can't be added. Songs from Apple Music can't be used; try a file you own, such as an MP3 or M4A."
            case .unreadable: "This file couldn't be read as a song. Try an MP3, M4A, WAV or AIFF file."
            case .noSound: "This file has no sound to use."
            }
        }
    }

    private static let log = Logger(subsystem: "clipaday", category: "export")

    static func folder() throws -> URL {
        let folder = try FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("Music", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// A built-in song's file is in the app; the user's own is the app's copy.
    static func url(for song: Song) throws -> URL {
        if song.isBuiltIn {
            guard let url = Bundle.main.url(forResource: song.path, withExtension: nil) else { throw ImportError.unreadable }
            return url
        }
        return try folder().appendingPathComponent(song.path)
    }

    /// The songs that come with the app, from `BuiltInSongs.json` beside their files.
    static let builtInSongs: [BuiltInSong] = {
        guard let url = Bundle.main.url(forResource: "BuiltInSongs", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let songs = try? JSONDecoder().decode([BuiltInSong].self, from: data) else {
            log.error("Built-in songs couldn't be read")
            return []
        }
        return songs
    }()

    /// Copies a file chosen in the Files picker into the app and reads its details. The
    /// original is only read. Throws `ImportError` for files that can't be used.
    static func importSong(from picked: URL) async throws -> Song {
        let isScoped = picked.startAccessingSecurityScopedResource()
        defer { if isScoped { picked.stopAccessingSecurityScopedResource() } }

        let ext = picked.pathExtension.isEmpty ? "m4a" : picked.pathExtension.lowercased()
        let path = "\(UUID().uuidString).\(ext)"
        let copy = try folder().appendingPathComponent(path)
        // Coordinated, so a file still downloading from iCloud Drive arrives whole.
        var coordinationError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: picked, options: .withoutChanges, error: &coordinationError) { url in
            do { try FileManager.default.copyItem(at: url, to: copy) } catch { copyError = error }
        }
        if let error = coordinationError ?? copyError {
            log.error("Couldn't copy the song: \(error.localizedDescription)")
            throw ImportError.unreadable
        }

        do {
            let asset = AVURLAsset(url: copy)
            if try await asset.load(.hasProtectedContent) { throw ImportError.protected }
            guard try await asset.load(.isPlayable) else { throw ImportError.unreadable }
            guard !(try await asset.loadTracks(withMediaType: .audio)).isEmpty else { throw ImportError.noSound }
            let duration = try await asset.load(.duration).seconds
            guard duration.isFinite, duration > 0 else { throw ImportError.unreadable }
            let metadata = (try? await asset.load(.commonMetadata)) ?? []
            return Song(
                path: path,
                title: await string(.commonIdentifierTitle, in: metadata),
                artist: await string(.commonIdentifierArtist, in: metadata),
                fileName: picked.lastPathComponent,
                duration: duration
            )
        } catch {
            try? FileManager.default.removeItem(at: copy)
            if error is ImportError { throw error }
            log.error("Couldn't read the song: \(error.localizedDescription)")
            throw ImportError.unreadable
        }
    }

    /// Clears copies no export uses any more, keeping the files named in `keeping`. The
    /// user's own files are never touched.
    static func removeAll(keeping: Set<String>) {
        guard let folder = try? folder(),
              let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return }
        for file in files where !keeping.contains(file.lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// Clears every copied song. Each export starts without music, so copies from earlier
    /// ones aren't needed; the user's own files are never touched.
    static func removeAll() {
        guard let folder = try? folder(),
              let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return }
        for file in files { try? FileManager.default.removeItem(at: file) }
    }

    static func remove(_ song: Song) {
        // Built-in songs belong to the app.
        guard !song.isBuiltIn, let url = try? url(for: song) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    private static func string(_ identifier: AVMetadataIdentifier, in metadata: [AVMetadataItem]) async -> String? {
        guard let item = AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: identifier).first,
              let value = try? await item.load(.stringValue) else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
