import AVFoundation
import os

/// The raw result of one Live Photo capture, before it is moved into app storage.
nonisolated struct CapturedLivePhoto: Sendable {
    /// HEIC data exactly as the camera produced it. It carries the content identifier
    /// that pairs it with the movie, so it must be written to disk unchanged.
    let stillData: Data
    /// Temporary file the camera wrote the paired movie to.
    let movieURL: URL
}

/// A plain still, before it is moved into app storage.
nonisolated struct CapturedPhoto: Sendable {
    let data: Data
    /// "heic" when the camera could encode HEVC, otherwise "jpg".
    let fileExtension: String
}

/// Owns the capture session and takes Live Photos, photos and videos.
///
/// Live Photo capture is driven entirely by `AVCapturePhotoOutput`, so it works whatever
/// the user has set in the Camera app.
///
/// There is one shared instance. A view that made its own could end up with two sessions
/// on the same camera if SwiftUI rebuilt it, and iOS interrupts one of them, leaving a
/// black preview and black captures.
nonisolated final class LivePhotoCaptureService: NSObject, @unchecked Sendable {
    static let shared = LivePhotoCaptureService()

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

    enum Mode: Sendable {
        case livePhoto
        case video
        case photo

        /// Live Photos and photos both come from the photo output.
        var usesPhotoOutput: Bool { self != .video }
    }

    /// Longest in-app video. A day's clip only needs a few seconds, and this keeps
    /// a forgotten recording from filling the phone.
    static let maxVideoDuration: Double = 60

    private let photoOutput = AVCapturePhotoOutput()
    // Live Photo capture is unavailable while a movie output is in the session, so only
    // one of the two outputs is attached at a time.
    private let movieOutput = AVCaptureMovieFileOutput()
    private var desiredMode: Mode = .livePhoto
    private var activeMode: Mode = .livePhoto
    private var recorder: MovieRecorder?
    // Session configuration and startRunning() block, so all session work runs here,
    // off the main thread. Every mutable property below is only touched on this queue.
    private let queue = DispatchQueue(label: "everyframe.capture-session")
    private var isConfigured = false
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var rotationObservation: NSKeyValueObservation?
    private var onRotationChange: (@MainActor @Sendable (Double) -> Void)?
    /// Whether a screen currently wants the camera. Stops that arrive before a slow
    /// start (waiting on a permission prompt) finishes must still win.
    private var isWanted = false
    private let log = Logger(subsystem: "everyframe", category: "camera")

    private override init() {
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(sessionWasInterrupted), name: AVCaptureSession.wasInterruptedNotification, object: session)
        center.addObserver(self, selector: #selector(sessionInterruptionEnded), name: AVCaptureSession.interruptionEndedNotification, object: session)
        center.addObserver(self, selector: #selector(sessionRuntimeError), name: AVCaptureSession.runtimeErrorNotification, object: session)
    }
    // AVCapturePhotoOutput holds its delegate weakly, so in-flight captures are kept alive here.
    private var processors: [Int64: LivePhotoCaptureProcessor] = [:]

    /// Starts the camera. `onRotationChange` receives the horizon-level capture angle
    /// whenever the phone is turned; it follows the physical device, not the interface.
    func start(onRotationChange: @escaping @MainActor @Sendable (Double) -> Void) async throws {
        queue.async {
            self.isWanted = true
            self.onRotationChange = onRotationChange
        }

        guard await AVCaptureDevice.requestAccess(for: .video) else {
            throw CaptureError.cameraAccessDenied
        }
        // Sound is optional: without the microphone, clips are recorded silent.
        let canRecordSound = await AVCaptureDevice.requestAccess(for: .audio)

        try await onQueue {
            guard self.isWanted else {
                self.log.info("Start skipped: the camera screen closed first")
                return
            }
            try self.configureIfNeeded()
            if canRecordSound { self.addMicrophoneIfNeeded() }
            if let angle = self.rotationCoordinator?.videoRotationAngleForHorizonLevelCapture {
                self.report(angle)
            }
            if !self.session.isRunning {
                self.session.startRunning()
            }
            self.log.info("Session running: \(self.session.isRunning), interrupted: \(self.session.isInterrupted)")
        }
    }

    /// Switches between Live Photo and video by swapping outputs. Safe to call before start.
    func setMode(_ mode: Mode) {
        queue.async {
            self.desiredMode = mode
            if self.isConfigured { self.applyMode() }
        }
    }

    /// Records until `stopRecording()` or the time limit. `onFinish` gets the movie file.
    func startRecording(onFinish: @escaping @MainActor @Sendable (Result<URL, Error>) -> Void) {
        queue.async {
            guard self.activeMode == .video, !self.movieOutput.isRecording else { return }
            if let angle = self.rotationCoordinator?.videoRotationAngleForHorizonLevelCapture,
               let connection = self.movieOutput.connection(with: .video),
               connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString)
                .appendingPathExtension("mov")
            let recorder = MovieRecorder { result in
                self.queue.async { self.recorder = nil }
                if case .failure(let error) = result {
                    self.log.error("Recording failed: \(error.localizedDescription)")
                }
                Task { @MainActor in onFinish(result) }
            }
            self.recorder = recorder
            self.movieOutput.startRecording(to: url, recordingDelegate: recorder)
            self.log.info("Recording started")
        }
    }

    func stopRecording() {
        queue.async {
            if self.movieOutput.isRecording { self.movieOutput.stopRecording() }
        }
    }

    func stop() {
        queue.async {
            // Closing the camera mid-recording abandons that recording.
            if self.movieOutput.isRecording {
                self.recorder?.discard = true
                self.movieOutput.stopRecording()
            }
            self.isWanted = false
            self.onRotationChange = nil
            if self.session.isRunning {
                self.session.stopRunning()
                self.log.info("Session stopped")
            }
        }
    }

    func captureLivePhoto() async throws -> CapturedLivePhoto {
        let result = try await capture(isLive: true)
        guard let movieURL = result.movieURL else { throw CaptureError.missingMovie }
        return CapturedLivePhoto(stillData: result.data, movieURL: movieURL)
    }

    /// A still without the Live Photo's movie.
    func capturePhoto() async throws -> CapturedPhoto {
        let result = try await capture(isLive: false)
        return CapturedPhoto(data: result.data, fileExtension: result.isHEIC ? "heic" : "jpg")
    }

    private func capture(isLive: Bool) async throws -> PhotoCaptureResult {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                guard self.activeMode == (isLive ? .livePhoto : .photo),
                      !isLive || self.photoOutput.isLivePhotoCaptureEnabled else {
                    continuation.resume(throwing: isLive ? CaptureError.livePhotoUnsupported : CaptureError.cameraUnavailable)
                    return
                }

                let settings = self.makeSettings(isLive: isLive)

                // The UI is portrait-only, but the coordinator follows the physical device,
                // so photos taken while holding the phone sideways still come out upright.
                if let angle = self.rotationCoordinator?.videoRotationAngleForHorizonLevelCapture,
                   let connection = self.photoOutput.connection(with: .video),
                   connection.isVideoRotationAngleSupported(angle) {
                    connection.videoRotationAngle = angle
                }

                self.log.info("Capturing. Running: \(self.session.isRunning), interrupted: \(self.session.isInterrupted)")
                let id = settings.uniqueID
                let processor = LivePhotoCaptureProcessor(expectsMovie: isLive) { result in
                    self.queue.async { self.processors[id] = nil }
                    switch result {
                    case .success(let capture):
                        self.log.info("Captured \(capture.data.count) bytes, movie: \(capture.movieURL?.lastPathComponent ?? "none")")
                    case .failure(let error):
                        self.log.error("Capture failed: \(error.localizedDescription)")
                    }
                    continuation.resume(with: result)
                }
                self.processors[id] = processor
                self.photoOutput.capturePhoto(with: settings, delegate: processor)
            }
        }
    }

    // MARK: - Private

    /// Camera and photo output. The microphone is added separately, only when allowed,
    /// so capture still works without it.
    private func configureIfNeeded() throws {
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
        ) { [weak self] coordinator, _ in
            let angle = coordinator.videoRotationAngleForHorizonLevelCapture
            self?.queue.async { self?.report(angle) }
        }
        rotationCoordinator = coordinator
        isConfigured = true
        applyMode()
        log.info("Configured \(camera.localizedName), Live Photo: \(self.photoOutput.isLivePhotoCaptureEnabled)")
    }

    /// Adds the microphone, once access is allowed. Its sound goes into videos and into
    /// Live Photos' movies; plain photos ignore it. Runs on `queue`.
    private func addMicrophoneIfNeeded() {
        guard !session.inputs.contains(where: { ($0 as? AVCaptureDeviceInput)?.device.hasMediaType(.audio) == true }),
              let microphone = AVCaptureDevice.default(for: .audio),
              let input = try? AVCaptureDeviceInput(device: microphone) else { return }
        session.beginConfiguration()
        if session.canAddInput(input) {
            session.addInput(input)
            // A new input can reset Live Photo capture, so it's turned back on.
            if session.outputs.contains(photoOutput) {
                photoOutput.isLivePhotoCaptureEnabled = photoOutput.isLivePhotoCaptureSupported
            }
            log.info("Microphone added")
        } else {
            log.error("Couldn't add the microphone")
        }
        session.commitConfiguration()
    }

    /// Attaches the output for `desiredMode`. Runs on `queue`.
    private func applyMode() {
        guard desiredMode != activeMode else { return }
        // Live Photo and photo share the photo output, which stays Live Photo-enabled so
        // switching between them is instant; a photo just asks for no movie.
        if desiredMode.usesPhotoOutput, activeMode.usesPhotoOutput {
            activeMode = desiredMode
            log.info("Mode: \(String(describing: self.activeMode))")
            return
        }
        session.beginConfiguration()
        switch desiredMode {
        case .video:
            session.removeOutput(photoOutput)
            session.sessionPreset = .high
            if session.canAddOutput(movieOutput) { session.addOutput(movieOutput) }
            movieOutput.maxRecordedDuration = CMTime(seconds: Self.maxVideoDuration, preferredTimescale: 600)
        case .livePhoto, .photo:
            session.removeOutput(movieOutput)
            session.sessionPreset = .photo
            if session.canAddOutput(photoOutput) { session.addOutput(photoOutput) }
            // Re-enabled each time: the setting doesn't survive the output being removed.
            photoOutput.isLivePhotoCaptureEnabled = photoOutput.isLivePhotoCaptureSupported
        }
        session.commitConfiguration()
        activeMode = desiredMode
        log.info("Mode: \(String(describing: self.activeMode))")
    }

    /// Passes the angle to whichever camera screen is open. Runs on `queue`.
    private func report(_ angle: Double) {
        guard let handler = onRotationChange else { return }
        Task { @MainActor in handler(angle) }
    }

    @objc private func sessionWasInterrupted(_ notification: Notification) {
        let reason = (notification.userInfo?[AVCaptureSessionInterruptionReasonKey] as? Int)
            .flatMap(AVCaptureSession.InterruptionReason.init(rawValue:))
        log.error("Session interrupted, reason \(String(describing: reason?.rawValue))")
    }

    @objc private func sessionInterruptionEnded(_ notification: Notification) {
        log.info("Session interruption ended")
    }

    @objc private func sessionRuntimeError(_ notification: Notification) {
        let error = notification.userInfo?[AVCaptureSessionErrorKey] as? AVError
        log.error("Session runtime error: \(String(describing: error?.localizedDescription))")
        // Media services can be reset by the system; restart if a screen still wants the camera.
        guard error?.code == .mediaServicesWereReset else { return }
        queue.async {
            if self.isWanted, !self.session.isRunning { self.session.startRunning() }
        }
    }

    private func makeSettings(isLive: Bool) -> AVCapturePhotoSettings {
        // HEIC + HEVC is preferred: JPEG/MOV pairs have been reported failing to save as
        // Live Photos on recent iOS (see CLAUDE.md).
        let settings = photoOutput.availablePhotoCodecTypes.contains(.hevc)
            ? AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.hevc])
            : AVCapturePhotoSettings()

        if isLive {
            settings.livePhotoMovieFileURL = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString)
                .appendingPathExtension("mov")
            if photoOutput.availableLivePhotoVideoCodecTypes.contains(.hevc) {
                settings.livePhotoVideoCodecType = .hevc
            }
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

private nonisolated struct PhotoCaptureResult: Sendable {
    let data: Data
    let movieURL: URL?
    let isHEIC: Bool
}

/// Collects the still, and for a Live Photo the movie, for one capture. AVFoundation
/// delivers them through separate callbacks, and only `didFinishCaptureFor` says all are done.
private nonisolated final class LivePhotoCaptureProcessor: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    private let completion: (Result<PhotoCaptureResult, Error>) -> Void
    private let expectsMovie: Bool
    private var photoData: Data?
    private var movieURL: URL?
    private var captureError: Error?

    init(expectsMovie: Bool, completion: @escaping (Result<PhotoCaptureResult, Error>) -> Void) {
        self.expectsMovie = expectsMovie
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
        } else if let photoData, movieURL != nil || !expectsMovie {
            // HEIC files are ISO media files, with "ftyp" four bytes in; JPEGs aren't.
            let isHEIC = photoData.count > 8 && photoData[4..<8] == Data("ftyp".utf8)
            completion(.success(PhotoCaptureResult(data: photoData, movieURL: movieURL, isHEIC: isHEIC)))
        } else if photoData == nil {
            completion(.failure(LivePhotoCaptureService.CaptureError.missingPhotoData))
        } else {
            completion(.failure(LivePhotoCaptureService.CaptureError.missingMovie))
        }
    }
}

/// Reports when a movie recording ends.
private nonisolated final class MovieRecorder: NSObject, AVCaptureFileOutputRecordingDelegate, @unchecked Sendable {
    private let completion: (Result<URL, Error>) -> Void
    /// Set when the camera closes mid-recording; the file is then thrown away.
    var discard = false

    init(completion: @escaping (Result<URL, Error>) -> Void) {
        self.completion = completion
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo url: URL, from connections: [AVCaptureConnection], error: Error?) {
        if discard {
            try? FileManager.default.removeItem(at: url)
            return
        }
        // Reaching the time limit reports an error, but the file is complete.
        if let error {
            let finished = (error as NSError).userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool ?? false
            if !finished {
                completion(.failure(error))
                return
            }
        }
        completion(.success(url))
    }
}
