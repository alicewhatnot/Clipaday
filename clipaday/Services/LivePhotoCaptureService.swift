import AVFoundation

/// The raw result of one Live Photo capture, before it is moved into app storage.
nonisolated struct CapturedLivePhoto: Sendable {
    /// HEIC data exactly as the camera produced it. It carries the content identifier
    /// that pairs it with the movie, so it must be written to disk unchanged.
    let stillData: Data
    /// Temporary file the camera wrote the paired movie to.
    let movieURL: URL
}

/// Owns the capture session and takes Live Photos.
///
/// Live Photo capture is driven entirely by `AVCapturePhotoOutput`, so it works whatever
/// the user has set in the Camera app.
nonisolated final class LivePhotoCaptureService: NSObject, @unchecked Sendable {
    enum CaptureError: LocalizedError {
        case cameraAccessDenied
        case cameraUnavailable
        case livePhotoUnsupported
        case missingPhotoData
        case missingMovie

        var errorDescription: String? {
            switch self {
            case .cameraAccessDenied: "Camera access is turned off. You can turn it on in Settings."
            case .cameraUnavailable: "No camera is available on this device."
            case .livePhotoUnsupported: "This device can't capture Live Photos."
            case .missingPhotoData: "The camera didn't return a photo."
            case .missingMovie: "The camera didn't return the Live Photo's video."
            }
        }
    }

    let session = AVCaptureSession()

    private let photoOutput = AVCapturePhotoOutput()
    // Session configuration and startRunning() block, so all session work runs here,
    // off the main thread. Every mutable property below is only touched on this queue.
    private let queue = DispatchQueue(label: "clipaday.capture-session")
    private var isConfigured = false
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var rotationObservation: NSKeyValueObservation?
    // AVCapturePhotoOutput holds its delegate weakly, so in-flight captures are kept alive here.
    private var processors: [Int64: LivePhotoCaptureProcessor] = [:]

    /// Starts the camera. `onRotationChange` receives the horizon-level capture angle
    /// whenever the phone is turned; it follows the physical device, not the interface.
    func start(onRotationChange: @escaping @MainActor @Sendable (Double) -> Void) async throws {
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            throw CaptureError.cameraAccessDenied
        }
        // Sound is optional: if the microphone is denied we still capture, just silently.
        let includeAudio = await AVCaptureDevice.requestAccess(for: .audio)

        try await onQueue {
            try self.configureIfNeeded(includeAudio: includeAudio, onRotationChange: onRotationChange)
            if !self.session.isRunning {
                self.session.startRunning()
            }
        }
    }

    func stop() {
        queue.async {
            if self.session.isRunning {
                self.session.stopRunning()
            }
        }
    }

    func captureLivePhoto() async throws -> CapturedLivePhoto {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                guard self.photoOutput.isLivePhotoCaptureEnabled else {
                    continuation.resume(throwing: CaptureError.livePhotoUnsupported)
                    return
                }

                let settings = self.makeSettings()

                // The UI is portrait-only, but the coordinator follows the physical device,
                // so photos taken while holding the phone sideways still come out upright.
                if let angle = self.rotationCoordinator?.videoRotationAngleForHorizonLevelCapture,
                   let connection = self.photoOutput.connection(with: .video),
                   connection.isVideoRotationAngleSupported(angle) {
                    connection.videoRotationAngle = angle
                }

                let id = settings.uniqueID
                let processor = LivePhotoCaptureProcessor { result in
                    self.queue.async { self.processors[id] = nil }
                    continuation.resume(with: result)
                }
                self.processors[id] = processor
                self.photoOutput.capturePhoto(with: settings, delegate: processor)
            }
        }
    }

    // MARK: - Private

    private func configureIfNeeded(
        includeAudio: Bool,
        onRotationChange: @escaping @MainActor @Sendable (Double) -> Void
    ) throws {
        guard !isConfigured else { return }

        guard let camera = AVCaptureDevice.default(for: .video) else {
            throw CaptureError.cameraUnavailable
        }
        let cameraInput = try AVCaptureDeviceInput(device: camera)

        session.beginConfiguration()
        defer { session.commitConfiguration() }

        session.sessionPreset = .photo

        guard session.canAddInput(cameraInput) else { throw CaptureError.cameraUnavailable }
        session.addInput(cameraInput)

        if includeAudio,
           let mic = AVCaptureDevice.default(for: .audio),
           let micInput = try? AVCaptureDeviceInput(device: mic),
           session.canAddInput(micInput) {
            session.addInput(micInput)
        }

        guard session.canAddOutput(photoOutput) else { throw CaptureError.cameraUnavailable }
        session.addOutput(photoOutput)

        // Live Photo support is only known once inputs and the output are in the session.
        guard photoOutput.isLivePhotoCaptureSupported else { throw CaptureError.livePhotoUnsupported }
        photoOutput.isLivePhotoCaptureEnabled = true
        photoOutput.maxPhotoQualityPrioritization = .quality

        let coordinator = AVCaptureDevice.RotationCoordinator(device: camera, previewLayer: nil)
        rotationObservation = coordinator.observe(
            \.videoRotationAngleForHorizonLevelCapture,
            options: [.initial, .new]
        ) { coordinator, _ in
            let angle = coordinator.videoRotationAngleForHorizonLevelCapture
            Task { @MainActor in onRotationChange(angle) }
        }
        rotationCoordinator = coordinator
        isConfigured = true
    }

    private func makeSettings() -> AVCapturePhotoSettings {
        // HEIC + HEVC is preferred: JPEG/MOV pairs have been reported failing to save as
        // Live Photos on recent iOS (see CLAUDE.md).
        let settings = photoOutput.availablePhotoCodecTypes.contains(.hevc)
            ? AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.hevc])
            : AVCapturePhotoSettings()

        settings.livePhotoMovieFileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("mov")

        if photoOutput.availableLivePhotoVideoCodecTypes.contains(.hevc) {
            settings.livePhotoVideoCodecType = .hevc
        }
        settings.photoQualityPrioritization = .balanced
        return settings
    }

    private func onQueue(_ work: @escaping @Sendable () throws -> Void) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                continuation.resume(with: Result { try work() })
            }
        }
    }
}

/// Collects the still and the movie for one capture. AVFoundation delivers them through
/// separate callbacks, and only `didFinishCaptureFor` says both are done.
private nonisolated final class LivePhotoCaptureProcessor: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    private let completion: (Result<CapturedLivePhoto, Error>) -> Void
    private var photoData: Data?
    private var movieURL: URL?
    private var captureError: Error?

    init(completion: @escaping (Result<CapturedLivePhoto, Error>) -> Void) {
        self.completion = completion
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if let error {
            captureError = error
        } else {
            photoData = photo.fileDataRepresentation()
        }
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingLivePhotoToMovieFileAt outputFileURL: URL,
        duration: CMTime,
        photoDisplayTime: CMTime,
        resolvedSettings: AVCaptureResolvedPhotoSettings,
        error: Error?
    ) {
        if let error {
            captureError = error
        } else {
            movieURL = outputFileURL
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        if let error = error ?? captureError {
            completion(.failure(error))
        } else if let photoData, let movieURL {
            completion(.success(CapturedLivePhoto(stillData: photoData, movieURL: movieURL)))
        } else if photoData == nil {
            completion(.failure(LivePhotoCaptureService.CaptureError.missingPhotoData))
        } else {
            completion(.failure(LivePhotoCaptureService.CaptureError.missingMovie))
        }
    }
}
