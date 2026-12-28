import Photos

/// Saves media to the camera roll. Only add-only access is ever requested:
/// the app never needs to read the user's library to save to it.
nonisolated enum PhotoLibraryService {
    enum SaveError: LocalizedError {
        case accessDenied

        var errorDescription: String? {
            "Saving to Photos is turned off. You can allow it in Settings."
        }
    }

    static func saveLivePhoto(stillURL: URL, movieURL: URL) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw SaveError.accessDenied
        }

        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            // Copy rather than move: the app keeps its own original after exporting.
            let options = PHAssetResourceCreationOptions()
            options.shouldMoveFile = false
            request.addResource(with: .photo, fileURL: stillURL, options: options)
            request.addResource(with: .pairedVideo, fileURL: movieURL, options: options)
        }
    }
}
