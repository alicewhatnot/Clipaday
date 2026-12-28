import ClipCore
import SwiftData
import SwiftUI

/// Full-screen camera for today's entry: a Live Photo, or a video.
struct CameraScreen: View {
    /// Today's existing entry, when the user has confirmed replacing it.
    var replacing: Entry?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @AppStorage(AppSettings.filmingPreference) private var preferenceRaw = ""

    private let camera = LivePhotoCaptureService.shared
    /// Horizon-level capture angle from the rotation coordinator; nil until the camera starts.
    @State private var captureAngle: Double?
    @State private var isCapturing = false
    @State private var mode: LivePhotoCaptureService.Mode = .livePhoto
    @State private var recordingStartedAt: Date?
    @State private var errorMessage: String?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            CameraPreview(session: camera.session)
                .ignoresSafeArea()

            VStack {
                HStack {
                    Button("Close", systemImage: "xmark") { dismiss() }
                        .labelStyle(.iconOnly)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(.ultraThinMaterial, in: .circle)
                    Spacer()
                }
                .padding(.horizontal)

                if showsRotateHint, let captureAngle {
                    RotateHintView(preference: preference ?? .horizontal)
                        // The UI stays portrait, so turn the hint to face the user.
                        .rotationEffect(.degrees(90 - captureAngle))
                        .animation(.easeInOut, value: captureAngle)
                        .padding(.top, 8)
                        .transition(.opacity)
                }

                Spacer()

                if let recordingStartedAt {
                    RecordingTimer(startedAt: recordingStartedAt)
                }

                shutterButton
                    .padding(.bottom, 12)

                modePicker
                    .padding(.bottom, 24)
            }
            .animation(.easeInOut, value: showsRotateHint)
        }
        #if DEBUG
        .overlay(alignment: .top) {
            CameraDiagnosticsOverlay().padding(.top, 60)
        }
        .onAppear { CameraDiagnostics.shared.add("Camera screen appeared") }
        #endif
        .statusBarHidden()
        .onChange(of: mode) { _, mode in camera.setMode(mode) }
        .task {
            camera.setMode(mode)
            do {
                try await camera.start { angle in captureAngle = angle }
                #if DEBUG
                // Testing aid: `-autoCapture YES` takes one Live Photo after 3 seconds and
                // writes it to Documents/debug-capture.* without creating an entry.
                if UserDefaults.standard.bool(forKey: "autoCapture") {
                    try await Task.sleep(for: .seconds(3))
                    let capture = try await camera.captureLivePhoto()
                    let folder = URL.documentsDirectory
                    try capture.stillData.write(to: folder.appending(path: "debug-capture.heic"))
                    try? FileManager.default.removeItem(at: folder.appending(path: "debug-capture.mov"))
                    try FileManager.default.moveItem(at: capture.movieURL, to: folder.appending(path: "debug-capture.mov"))
                    CameraDiagnostics.shared.add("Auto capture written: \(capture.stillData.count) bytes")
                }
                #endif
            } catch is CancellationError {
                // The screen closed while starting.
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        .onDisappear {
            #if DEBUG
            CameraDiagnostics.shared.add("Camera screen disappeared")
            #endif
            camera.stop()
        }
        .alert(
            "Something went wrong",
            isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }),
            actions: { Button("OK", role: .cancel) {} },
            message: { Text(errorMessage ?? "") }
        )
    }

    private var preference: FilmingPreference? { FilmingPreference(rawValue: preferenceRaw) }

    private var showsRotateHint: Bool {
        RotateHint.shouldShow(
            holding: captureAngle.map(Orientation.init(captureRotationAngle:)),
            preference: preference
        )
    }

    private var isRecording: Bool { recordingStartedAt != nil }

    private var modePicker: some View {
        HStack(spacing: 28) {
            modeButton("LIVE PHOTO", for: .livePhoto)
            modeButton("VIDEO", for: .video)
        }
        .font(.footnote.weight(.semibold))
        .disabled(isRecording || isCapturing)
        .opacity(isRecording ? 0 : 1)
    }

    private func modeButton(_ title: LocalizedStringKey, for option: LivePhotoCaptureService.Mode) -> some View {
        Button(title) { mode = option }
            .foregroundStyle(mode == option ? Color.yellow : .white)
            .accessibilityAddTraits(mode == option ? .isSelected : [])
    }

    private var shutterButton: some View {
        Button {
            switch mode {
            case .livePhoto: Task { await capture() }
            case .video: toggleRecording()
            }
        } label: {
            ZStack {
                Circle().stroke(.white, lineWidth: 4).frame(width: 76, height: 76)
                switch mode {
                case .livePhoto:
                    Circle().fill(.white).frame(width: 62, height: 62)
                case .video:
                    RoundedRectangle(cornerRadius: isRecording ? 6 : 31)
                        .fill(.red)
                        .frame(width: isRecording ? 30 : 62, height: isRecording ? 30 : 62)
                }
                if isCapturing {
                    ProgressView().tint(mode == .video ? .white : .black)
                }
            }
            .animation(.snappy, value: isRecording)
        }
        .disabled(isCapturing)
        .accessibilityLabel(shutterLabel)
    }

    private var shutterLabel: LocalizedStringKey {
        switch mode {
        case .livePhoto: "Take Live Photo"
        case .video: isRecording ? "Stop Recording" : "Record Video"
        }
    }

    /// Today's day, fixed at the moment of capture, in the time zone the user is in.
    private struct CaptureMoment {
        let capturedAt: Date
        let timeZone: TimeZone
        let day: DayKey
        /// The entry being replaced, if the user chose to replace today's clip.
        let existing: Entry?

        @MainActor
        init(store: EntryStore, replacing: Entry?) throws {
            capturedAt = .now
            timeZone = .current
            day = DayKey(date: capturedAt, timeZone: timeZone)
            // Checked before capturing so a filled day never leaves an unused file behind.
            // Only the entry the user chose to replace may already be there; if midnight
            // has passed since, today is a new day and this becomes a normal add.
            let found = try store.entry(for: day)
            if let found, found != replacing { throw EntryRules.Violation.dayAlreadyFilled }
            existing = found
        }
    }

    private func capture() async {
        isCapturing = true
        defer { isCapturing = false }
        let store = EntryStore(context: modelContext)
        do {
            let moment = try CaptureMoment(store: store, replacing: replacing)
            let capture = try await camera.captureLivePhoto()
            let media = try MediaStore.saveLivePhoto(capture)
            let size = try MediaInspector.displaySize(ofImageAt: MediaStore.url(for: media.mediaPath))
            try save(.livePhoto, media: media, size: size, at: moment, in: store)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func toggleRecording() {
        if isRecording {
            camera.stopRecording()
            return
        }
        let store = EntryStore(context: modelContext)
        do {
            let moment = try CaptureMoment(store: store, replacing: replacing)
            recordingStartedAt = moment.capturedAt
            camera.startRecording { result in
                Task { await finishRecording(result, moment: moment, store: store) }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func finishRecording(_ result: Result<URL, Error>, moment: CaptureMoment, store: EntryStore) async {
        recordingStartedAt = nil
        isCapturing = true
        defer { isCapturing = false }
        do {
            let url = try result.get()
            let size = try await MediaInspector.displaySize(ofVideoAt: url)
            let media = try MediaStore.adoptFile(at: url)
            try save(.video, media: media, size: size, at: moment, in: store)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func save(_ kind: MediaKind, media: StoredMedia, size: DisplaySize, at moment: CaptureMoment, in store: EntryStore) throws {
        if let existing = moment.existing {
            try store.replace(
                existing,
                with: .capture,
                today: moment.day,
                kind: kind,
                media: media,
                displaySize: size,
                capturedAt: moment.capturedAt,
                timeZone: moment.timeZone
            )
        } else {
            try store.add(
                .capture,
                day: moment.day,
                today: moment.day,
                kind: kind,
                media: media,
                displaySize: size,
                capturedAt: moment.capturedAt,
                timeZone: moment.timeZone
            )
        }
    }
}

/// Elapsed time while recording, like the Camera app's red counter.
private struct RecordingTimer: View {
    let startedAt: Date

    var body: some View {
        TimelineView(.periodic(from: startedAt, by: 1)) { context in
            Text(Duration.seconds(max(0, context.date.timeIntervalSince(startedAt))), format: .time(pattern: .minuteSecond))
                .font(.callout.monospacedDigit().weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(.red, in: .capsule)
        }
        .padding(.bottom, 12)
        .accessibilityLabel("Recording")
    }
}

/// A small nudge that the phone is held differently from the user's usual way.
/// Purely informational: it never blocks capture and ignores touches.
private struct RotateHintView: View {
    let preference: FilmingPreference

    var body: some View {
        Label(text, systemImage: "rotate.right")
            .font(.footnote.weight(.medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.ultraThinMaterial, in: .capsule)
            .environment(\.colorScheme, .dark)
            .allowsHitTesting(false)
            .accessibilityLabel(text)
    }

    private var text: String {
        switch preference {
        case .horizontal: String(localized: "Turn sideways for horizontal")
        case .vertical: String(localized: "Turn upright for vertical")
        }
    }
}
