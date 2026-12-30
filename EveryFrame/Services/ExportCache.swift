import MainFrame
import Foundation
import os
import Synchronization

/// The app's rebuildable caches: rendered clips, clip sounds, Openings and Endings,
/// finished videos, song waveforms and clips fetched from Photos. All are in the system
/// Caches folder, which iOS can clear when space is low; this measures them for Settings,
/// clears them on request and trims anything unused for a while (`CachePolicy`).
nonisolated enum ExportCache {
    enum Kind: CaseIterable, Sendable {
        case clips, sounds, bookends, videos, photos
    }

    /// Rendered Openings and Endings are named with this, so they can be told apart from
    /// rendered days in the shared Segments folder.
    static let bookendPrefix = "bookend-"
    private static let log = Logger(subsystem: "everyframe", category: "export")
    /// Exports running now. Nothing is cleared or trimmed while one is, as it may be
    /// reading or writing these files.
    private static let running = Mutex(0)

    static func exportStarted() { running.withLock { $0 += 1 } }
    static func exportEnded() { running.withLock { $0 = max(0, $0 - 1) } }
    static var isExporting: Bool { running.withLock { $0 } > 0 }

    /// A cache hit: true if the file is there, marking it as just used so trimming keeps it.
    static func use(_ url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        try? FileManager.default.setAttributes([.modificationDate: Date.now], ofItemAtPath: url.path)
        return true
    }

    /// Bytes in each cache. Reads the disk, so call it off the main thread.
    @concurrent
    static func sizes() async -> [Kind: Int64] {
        var sizes = Dictionary(uniqueKeysWithValues: Kind.allCases.map { ($0, Int64(0)) })
        for (folder, file) in files() {
            let bytes = (try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0
            sizes[kind(of: file, in: folder), default: 0] += Int64(bytes)
        }
        return sizes
    }

    /// Removes everything of the given kinds (all of them by default), unless an export
    /// is running. Returns whether it did.
    @concurrent
    @discardableResult
    static func clear(_ kinds: Set<Kind> = Set(Kind.allCases)) async -> Bool {
        guard !isExporting else { return false }
        for (folder, file) in files() where kinds.contains(kind(of: file, in: folder)) {
            try? FileManager.default.removeItem(at: file)
        }
        log.info("Cleared \(kinds.count) export caches")
        return true
    }

    /// Removes files not used for a while, and unfinished renders. Run at launch.
    @concurrent
    static func trim(now: Date = .now) async {
        guard !isExporting else { return }
        var removed = 0
        for (_, file) in files() {
            guard let lastUsed = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  CachePolicy.shouldTrim(lastUsed: lastUsed, isPartial: CachePolicy.isPartial(fileName: file.lastPathComponent), now: now)
            else { continue }
            try? FileManager.default.removeItem(at: file)
            removed += 1
        }
        if removed > 0 { log.info("Trimmed \(removed) unused cache files") }
    }

    // MARK: - Private

    private enum Folder { case segments, exports, waveforms, photos }

    private static func folderURLs() -> [(Folder, URL)] {
        var folders: [(Folder, URL)] = []
        if let segments = try? ExportService.segmentsFolder() { folders.append((.segments, segments)) }
        if let exports = try? ExportService.exportsFolder() { folders.append((.exports, exports)) }
        if let waveforms = try? WaveformService.folder() { folders.append((.waveforms, waveforms)) }
        if let photos = try? PhotoLibraryMedia.cacheFolder() { folders.append((.photos, photos)) }
        return folders
    }

    private static func files() -> [(Folder, URL)] {
        folderURLs().flatMap { folder, url in
            ((try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .contentModificationDateKey])) ?? [])
                .map { (folder, $0) }
        }
    }

    private static func kind(of file: URL, in folder: Folder) -> Kind {
        switch folder {
        case .exports: return .videos
        case .waveforms: return .sounds
        case .photos: return .photos
        case .segments:
            let name = file.lastPathComponent
            if name.hasPrefix(bookendPrefix) { return .bookends }
            if file.pathExtension == "caf" || file.pathExtension == "silent" || name.contains(".caf.") { return .sounds }
            return .clips
        }
    }
}
