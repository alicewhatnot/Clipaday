import ClipCore
import SwiftData
import SwiftUI

/// Full-screen Live Photo camera for today's entry.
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

                shutterButton
                    .padding(.bottom, 32)
            }
            .animation(.easeInOut, value: showsRotateHint)
        }
        .statusBarHidden()
        .task {
            do {
                try await camera.start { angle in captureAngle = angle }
            } catch is CancellationError {
                // The screen closed while starting.
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        .onDisappear { camera.stop() }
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

    private var shutterButton: some View {
        Button {
            Task { await capture() }
        } label: {
            ZStack {
                Circle().stroke(.white, lineWidth: 4).frame(width: 76, height: 76)
                Circle().fill(.white).frame(width: 62, height: 62)
                if isCapturing {
                    ProgressView().tint(.black)
                }
            }
        }
        .disabled(isCapturing)
        .accessibilityLabel("Take Live Photo")
    }

    private func capture() async {
        isCapturing = true
        defer { isCapturing = false }

        // The day is fixed at the moment of capture, in the time zone the user is in.
        let capturedAt = Date.now
        let timeZone = TimeZone.current
        let day = DayKey(date: capturedAt, timeZone: timeZone)
        let store = EntryStore(context: modelContext)

        do {
            // Check before capturing so a filled day never leaves an unused file behind.
            // Only the entry the user chose to replace may already be there; if midnight
            // has passed since, today is a new day and this becomes a normal add.
            let existing = try store.entry(for: day)
            if let existing, existing != replacing { throw EntryRules.Violation.dayAlreadyFilled }

            let capture = try await camera.captureLivePhoto()
            let media = try MediaStore.saveLivePhoto(capture)
            let size = try MediaInspector.displaySize(ofImageAt: MediaStore.url(for: media.mediaPath))
            if let existing {
                try store.replace(
                    existing,
                    with: .capture,
                    today: day,
                    kind: .livePhoto,
                    media: media,
                    displaySize: size,
                    capturedAt: capturedAt,
                    timeZone: timeZone
                )
            } else {
                try store.add(
                    .capture,
                    day: day,
                    today: day,
                    kind: .livePhoto,
                    media: media,
                    displaySize: size,
                    capturedAt: capturedAt,
                    timeZone: timeZone
                )
            }
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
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
