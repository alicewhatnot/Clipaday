import PhotosUI
import SwiftUI

/// Plays a Live Photo with the system view, so it behaves like it does in Photos:
/// touch and hold to replay.
struct LivePhotoPlayer: UIViewRepresentable {
    let livePhoto: PHLivePhoto

    func makeUIView(context: Context) -> PHLivePhotoView {
        let view = PHLivePhotoView()
        view.contentMode = .scaleAspectFit
        view.clipsToBounds = true
        return view
    }

    func updateUIView(_ view: PHLivePhotoView, context: Context) {
        guard view.livePhoto !== livePhoto else { return }
        view.livePhoto = livePhoto
        // Play once on opening the day. Deferred a turn of the run loop: playback asked
        // for before the view is on screen is silently ignored.
        DispatchQueue.main.async {
            view.startPlayback(with: .full)
        }
    }
}

nonisolated enum LivePhotoLoader {
    enum LoadError: LocalizedError {
        case failed

        var errorDescription: String? { "This Live Photo couldn't be loaded." }
    }

    /// Builds a playable Live Photo from a still and movie on disk.
    /// This only succeeds when the two files carry matching identifiers, so it doubles
    /// as an early check that the pair will also save to Photos as a Live Photo.
    @MainActor
    static func load(stillURL: URL, movieURL: URL) async throws -> PHLivePhoto {
        try await withCheckedThrowingContinuation { continuation in
            // The handler can fire more than once (a degraded version first), but a
            // continuation may only be resumed once.
            var resumed = false
            PHLivePhoto.request(
                withResourceFileURLs: [stillURL, movieURL],
                placeholderImage: nil,
                targetSize: .zero,
                contentMode: .aspectFit
            ) { livePhoto, info in
                guard !resumed else { return }
                if (info[PHLivePhotoInfoIsDegradedKey] as? Bool) == true { return }
                resumed = true
                if let livePhoto {
                    continuation.resume(returning: livePhoto)
                } else {
                    continuation.resume(throwing: (info[PHLivePhotoInfoErrorKey] as? Error) ?? LoadError.failed)
                }
            }
        }
    }
}
