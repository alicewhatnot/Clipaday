import MainFrame
import Photos

/// Saves media to the camera roll. Only add-only access is ever requested:
/// the app never needs to read the user's library to save to it.
nonisolated enum PhotoLibraryService {
    enum SaveError: LocalizedError {
        case accessDenied
        case missingPairedVideo

        var errorDescription: String? {
            switch self {
            case .accessDenied: "Saving to Photos is turned off. You can allow it in Settings."
            case .missingPairedVideo: "This Live Photo's video is missing."
            }
        }
    }

    /// Saves the original files unchanged. The app keeps its own copy.
    static func save(kind: MediaKind, mediaURL: URL, pairedVideoURL: URL?) async throws {
        if kind == .livePhoto, pairedVideoURL == nil { throw SaveError.missingPairedVideo }

        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw SaveError.accessDenied
        }

        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            // Copy rather than move: the app keeps its own original after exporting.
            let options = PHAssetResourceCreationOptions()
            options.shouldMoveFile = false
            switch kind {
            case .photo:
                request.addResource(with: .photo, fileURL: mediaURL, options: options)
            case .video:
                request.addResource(with: .video, fileURL: mediaURL, options: options)
            case .livePhoto:
                request.addResource(with: .photo, fileURL: mediaURL, options: options)
                if let pairedVideoURL {
                    request.addResource(with: .pairedVideo, fileURL: pairedVideoURL, options: options)
                }
            }
        }
    }
}
