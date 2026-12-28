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

/// Owns the capture session and takes Live Photos.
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
    private let queue = DispatchQueue(label: "clipaday.capture-session")
    private var isConfigured = false
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var rotationObservation: NSKeyValueObservation?
    private var onRotationChange: (@MainActor @Sendable (Double) -> Void)?
    /// Whether a screen currently wants the camera. Stops that arrive before a slow
    /// start (waiting on a permission prompt) finishes must still win.
    private var isWanted = false
    private let log = Logger(subsystem: "clipaday", category: "camera")

    /// Logs, and in debug builds also shows the line on the camera screen.
    private func note(_ message: String) {
        log.info("\(message, privacy: .public)")
        #if DEBUG
        Task { @MainActor in CameraDiagnostics.shared.add(message) }
        #endif
    }

    /// A snapshot of the session, for diagnosing a blank camera. Runs on `queue`.
    private func describeSession(_ label: String) {
        let video = AVCaptureDevice.authorizationStatus(for: .video).rawValue
        let audio = AVCaptureDevice.authorizationStatus(for: .audio).rawValue
        let inputs = session.inputs.compactMap { ($0 as? AVCaptureDeviceInput)?.device.localizedName }
        let outputs = session.outputs.map { String(describing: type(of: $0)) }
        note("\(label): running \(session.isRunning), interrupted \(session.isInterrupted), auth v\(video) a\(audio), in \(inputs), out \(outputs), preset \(session.sessionPreset.rawValue)")
        if let device = (session.inputs.first as? AVCaptureDeviceInput)?.device {
            note("Device: connected \(device.isConnected), suspended \(device.isSuspended), ISO \(Int(device.iso)), exposure \(String(format: "%.4f", device.exposureDuration.seconds))s, adjusting \(device.isAdjustingExposure), format \(device.activeFormat.formatDescription.dimensions.width)x\(device.activeFormat.formatDescription.dimensions.height)")
        }
    }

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
        note("Start requested")
        queue.async {
            self.isWanted = true
            self.onRotationChange = onRotationChange
        }

        guard await AVCaptureDevice.requestAccess(for: .video) else {
            throw CaptureError.cameraAccessDenied
        }
        // Sound is optional: if the microphone is denied we still capture, just silently.
        let includeAudio = await AVCaptureDevice.requestAccess(for: .audio)

        try await onQueue {
            guard self.isWanted else {
                self.note("Start skipped: the camera screen closed first")
                return
            }
            try self.configureIfNeeded(includeAudio: includeAudio)
            if let angle = self.rotationCoordinator?.videoRotationAngleForHorizonLevelCapture {
                self.report(angle)
            }
            if !self.session.isRunning {
                self.session.startRunning()
            }
            self.describeSession("Started")
            // A second look once the camera has had time to deliver frames.
            self.queue.asyncAfter(deadline: .now() + 2) { self.describeSession("After 2s") }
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
                    self.note("Recording failed: \(error.localizedDescription)")
                }
                Task { @MainActor in onFinish(result) }
            }
            self.recorder = recorder
            self.movieOutput.startRecording(to: url, recordingDelegate: recorder)
            self.note("Recording started")
        }
    }

    func stopRecording() {
        queue.async {
            if self.movieOutput.isRecording { self.movieOutput.stopRecording() }
        }
    }

    func stop() {
        note("Stop requested")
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
                self.note("Session stopped")
            }
        }
    }

    func captureLivePhoto() async throws -> CapturedLivePhoto {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                guard self.activeMode == .livePhoto, self.photoOutput.isLivePhotoCaptureEnabled else {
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

                self.note("Capturing. Running: \(self.session.isRunning), interrupted: \(self.session.isInterrupted)")
                let id = settings.uniqueID
                let processor = LivePhotoCaptureProcessor { result in
                    self.queue.async { self.processors[id] = nil }
                    switch result {
                    case .success(let capture):
                        self.note("Captured \(capture.stillData.count) bytes and \(capture.movieURL.lastPathComponent)")
                    case .failure(let error):
                        self.note("Capture failed: \(error.localizedDescription)")
                    }
                    continuation.resume(with: result)
                }
                self.processors[id] = processor
                self.photoOutput.capturePhoto(with: settings, delegate: processor)
            }
        }
    }

    // MARK: - Private

    private func configureIfNeeded(includeAudio: Bool) throws {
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
        ) { [weak self] coordinator, _ in
            let angle = coordinator.videoRotationAngleForHorizonLevelCapture
            self?.queue.async { self?.report(angle) }
        }
        rotationCoordinator = coordinator
        isConfigured = true
        applyMode()
        note("Configured \(camera.localizedName), audio: \(includeAudio), Live Photo: \(self.photoOutput.isLivePhotoCaptureEnabled)")
    }

    /// Attaches the output for `desiredMode`. Runs on `queue`.
    private func applyMode() {
        guard desiredMode != activeMode else { return }
        session.beginConfiguration()
        switch desiredMode {
        case .video:
            session.removeOutput(photoOutput)
            session.sessionPreset = .high
            if session.canAddOutput(movieOutput) { session.addOutput(movieOutput) }
            movieOutput.maxRecordedDuration = CMTime(seconds: Self.maxVideoDuration, preferredTimescale: 600)
        case .livePhoto:
            session.removeOutput(movieOutput)
            session.sessionPreset = .photo
            if session.canAddOutput(photoOutput) { session.addOutput(photoOutput) }
            // Re-enabled each time: the setting doesn't survive the output being removed.
            photoOutput.isLivePhotoCaptureEnabled = photoOutput.isLivePhotoCaptureSupported
        }
        session.commitConfiguration()
        activeMode = desiredMode
        note("Mode: \(String(describing: self.activeMode))")
    }

    /// Passes the angle to whichever camera screen is open. Runs on `queue`.
    private func report(_ angle: Double) {
        guard let handler = onRotationChange else { return }
        Task { @MainActor in handler(angle) }
    }

    @objc private func sessionWasInterrupted(_ notification: Notification) {
        let reason = (notification.userInfo?[AVCaptureSessionInterruptionReasonKey] as? Int)
            .flatMap(AVCaptureSession.InterruptionReason.init(rawValue:))
        note("Session interrupted, reason \(String(describing: reason?.rawValue))")
    }

    @objc private func sessionInterruptionEnded(_ notification: Notification) {
        note("Session interruption ended")
    }

    @objc private func sessionRuntimeError(_ notification: Notification) {
        let error = notification.userInfo?[AVCaptureSessionErrorKey] as? AVError
        note("Session runtime error: \(String(describing: error?.localizedDescription))")
        // Media services can be reset by the system; restart if a screen still wants the camera.
        guard error?.code == .mediaServicesWereReset else { return }
        queue.async {
            if self.isWanted, !self.session.isRunning { self.session.startRunning() }
        }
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
