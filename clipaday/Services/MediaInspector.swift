import AVFoundation
import ClipCore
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
}
