import PhotosUI
import SwiftUI

/// Plays a Live Photo with the system view, looping until the day is closed.
struct LivePhotoPlayer: UIViewRepresentable {
    let livePhoto: PHLivePhoto
    /// Off with Reduce Motion: it stays still, and a touch and hold plays it as in Photos.
    var autoplays = true

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PHLivePhotoView {
        let view = PHLivePhotoView()
        view.delegate = context.coordinator
        // Clips are silent everywhere in the app.
        view.isMuted = true
        view.contentMode = .scaleAspectFit
        view.clipsToBounds = true
        return view
    }

    func updateUIView(_ view: PHLivePhotoView, context: Context) {
        context.coordinator.loops = autoplays
        guard view.livePhoto !== livePhoto else { return }
        view.livePhoto = livePhoto
        guard autoplays else { return }
        // Deferred a turn of the run loop: playback asked for before the view is on
        // screen is silently ignored.
        DispatchQueue.main.async {
            view.startPlayback(with: .full)
        }
    }

    final class Coordinator: NSObject, PHLivePhotoViewDelegate {
        var loops = true

        /// Starts again whenever playback ends, including after a touch and hold.
        func livePhotoView(_ livePhotoView: PHLivePhotoView, didEndPlaybackWith playbackStyle: PHLivePhotoViewPlaybackStyle) {
            guard loops, livePhotoView.window != nil else { return }
            livePhotoView.startPlayback(with: .full)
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
