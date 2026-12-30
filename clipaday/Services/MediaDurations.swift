import AVFoundation
import Foundation

/// How long each movie file is, read once and kept. A clip's file never changes (a
/// replaced clip gets a new path), so a length stays right. Export reads every clip's
/// length when it opens, and the Timeline again for its sound; for a year of clips,
/// reading them one at a time each time was slow.
actor MediaDurations {
    static let shared = MediaDurations()

    private var known: [URL: Double] = [:]

    /// Lengths of `urls` in seconds, several read at a time. Files that can't be read
    /// (missing, or still downloading) are left out and tried again next time.
    func durations(of urls: [URL]) async -> [URL: Double] {
        let missing = Array(Set(urls).subtracting(known.keys))
        if !missing.isEmpty {
            let read = await withTaskGroup(of: (URL, Double?).self) { group in
                var results: [(URL, Double?)] = []
                var next = missing.makeIterator()
                for _ in 0..<8 {
                    guard let url = next.next() else { break }
                    group.addTask { (url, await Self.read(url)) }
                }
                for await result in group {
                    results.append(result)
                    if let url = next.next() { group.addTask { (url, await Self.read(url)) } }
                }
                return results
            }
            for (url, duration) in read { if let duration { known[url] = duration } }
        }
        var found: [URL: Double] = [:]
        for url in urls { if let value = known[url] { found[url] = value } }
        return found
    }

    private static func read(_ url: URL) async -> Double? {
        guard let seconds = try? await AVURLAsset(url: url).load(.duration).seconds, seconds.isFinite, seconds > 0 else { return nil }
        return seconds
    }
}
