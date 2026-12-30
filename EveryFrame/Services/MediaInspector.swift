import AVFoundation
import MainFrame
import ImageIO

/// Reads how media will be displayed, without touching the files.
/// Captures and imports both go through here, so they're measured the same way.
nonisolated enum MediaInspector {
    enum InspectionError: LocalizedError {
        case unreadable

        var errorDescription: String? { "This file couldn't be read as a photo or video." }
    }

    /// Pixel size with the EXIF orientation applied.
    static func displaySize(ofImageAt url: URL) throws -> DisplaySize {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { throw InspectionError.unreadable }

        let exif = properties[kCGImagePropertyOrientation] as? Int
        return DisplaySize(pixelWidth: width, pixelHeight: height, exifOrientation: exif)
    }

    /// Track size with the preferred transform's rotation applied.
    static func displaySize(ofVideoAt url: URL) async throws -> DisplaySize {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw InspectionError.unreadable
        }
        let (naturalSize, transform) = try await track.load(.naturalSize, .preferredTransform)
        let degrees = atan2(transform.b, transform.a) * 180 / .pi
        return DisplaySize(
            naturalWidth: naturalSize.width,
            naturalHeight: naturalSize.height,
            rotationDegrees: degrees
        )
    }

    /// Whether a movie has a sound track. Recordings made with the microphone off, and
    /// many downloaded videos, have none. Nil when the file can't be read right now (being
    /// moved into iCloud, or still downloading), so it's checked again later rather than
    /// marked silent for good.
    /// A movie's length in seconds, or nil if it can't be read yet.
    static func duration(of url: URL) async -> Double? {
        guard let seconds = try? await AVURLAsset(url: url).load(.duration).seconds,
              seconds.isFinite, seconds > 0 else { return nil }
        return seconds
    }

    static func hasAudio(at url: URL) async -> Bool? {
        guard let tracks = try? await AVURLAsset(url: url).loadTracks(withMediaType: .audio) else { return nil }
        return !tracks.isEmpty
    }

    /// The track that is the movie's sound: see `ClipSoundTrack`.
    static func soundTrack(of asset: AVURLAsset) async throws -> AVAssetTrack? {
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        var enabled: [Bool] = []
        for track in tracks { enabled.append((try? await track.load(.isEnabled)) ?? true) }
        return ClipSoundTrack.index(enabled: enabled).map { tracks[$0] }
    }

    // MARK: - When it was taken

    /// Both readers place the clip using the day start from Settings.
    ///
    /// From EXIF `DateTimeOriginal`, in the time zone the photo was taken in when the
    /// camera recorded one. Nil when the photo has no date, e.g. a saved image.
    static func captureTime(ofImageAt url: URL) -> CaptureTime? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else { return nil }
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        guard let stamp = exif?[kCGImagePropertyExifDateTimeOriginal] as? String
            ?? tiff?[kCGImagePropertyTIFFDateTime] as? String
        else { return nil }
        let offset = exif?[kCGImagePropertyExifOffsetTimeOriginal] as? String
        return CaptureTime(exifDateTime: stamp, offset: offset, fallbackTimeZone: .current, dayStartsAt: AppSettings.dayStart)
    }

    /// From the QuickTime creation date, which iPhones write in local time with its
    /// offset; otherwise the container's creation date in the current time zone.
    static func captureTime(ofVideoAt url: URL) async -> CaptureTime? {
        let asset = AVURLAsset(url: url)
        if let metadata = try? await asset.load(.metadata),
           let item = AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: .quickTimeMetadataCreationDate).first,
           let string = try? await item.load(.stringValue),
           let time = CaptureTime(iso8601: string, fallbackTimeZone: .current, dayStartsAt: AppSettings.dayStart) {
            return time
        }
        guard let item = try? await asset.load(.creationDate) else { return nil }
        if let date = try? await item.load(.dateValue) {
            return CaptureTime(date: date, timeZone: .current, dayStartsAt: AppSettings.dayStart)
        }
        if let string = try? await item.load(.stringValue) {
            return CaptureTime(iso8601: string, fallbackTimeZone: .current, dayStartsAt: AppSettings.dayStart)
        }
        return nil
    }
}
