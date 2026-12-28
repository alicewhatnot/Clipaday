import PhotosUI
import SwiftUI

/// Prototype screen: take a Live Photo, keep it in app storage, play it back,
/// and save it to Photos.
struct ContentView: View {
    @State private var camera = LivePhotoCaptureService()
    @State private var stored: StoredLivePhoto? = PrototypeStore.load()
    @State private var livePhoto: PHLivePhoto?
    @State private var isShowingCamera = false
    @State private var isCapturing = false
    @State private var isSaving = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Group {
                if isShowingCamera || stored == nil {
                    cameraScreen
                } else {
                    reviewScreen
                }
            }
            .navigationTitle("Today")
            .navigationBarTitleDisplayMode(.inline)
            .alert(
                "Something went wrong",
                isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }),
                actions: { Button("OK", role: .cancel) {} },
                message: { Text(errorMessage ?? "") }
            )
        }
    }

    // MARK: - Camera

    private var cameraScreen: some View {
        ZStack(alignment: .bottom) {
            CameraPreview(session: camera.session)
                .ignoresSafeArea(edges: .bottom)

            shutterButton
                .padding(.bottom, 32)
        }
        .background(.black)
        .toolbar {
            if stored != nil {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { isShowingCamera = false }
                }
            }
        }
        .task {
            do {
                try await camera.start()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        .onDisappear { camera.stop() }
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
        do {
            let capture = try await camera.captureLivePhoto()
            let saved = try MediaStore.saveLivePhoto(capture)
            PrototypeStore.save(saved)
            stored = saved
            isShowingCamera = false
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Review

    private var reviewScreen: some View {
        VStack(spacing: 20) {
            ZStack(alignment: .topLeading) {
                if let livePhoto {
                    LivePhotoPlayer(livePhoto: livePhoto)
                    Image(uiImage: PHLivePhotoView.livePhotoBadgeImage(options: .overContent))
                        .padding(12)
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if let exportedAt = stored?.exportedAt {
                Label("Saved to Photos \(exportedAt.formatted(date: .omitted, time: .shortened))",
                      systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 12) {
                Button {
                    Task { await saveToPhotos() }
                } label: {
                    Label("Save to Photos", systemImage: "square.and.arrow.down")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(isSaving || livePhoto == nil)

                Button {
                    isShowingCamera = true
                } label: {
                    Label("Take New Live Photo", systemImage: "camera")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            .controlSize(.large)
        }
        .padding()
        .task(id: stored?.stillPath) { await loadLivePhoto() }
    }

    private func loadLivePhoto() async {
        guard let stored else { return }
        livePhoto = nil
        do {
            livePhoto = try await LivePhotoLoader.load(
                stillURL: MediaStore.url(for: stored.stillPath),
                movieURL: MediaStore.url(for: stored.moviePath)
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func saveToPhotos() async {
        guard var current = stored else { return }
        isSaving = true
        defer { isSaving = false }
        do {
            try await PhotoLibraryService.saveLivePhoto(
                stillURL: MediaStore.url(for: current.stillPath),
                movieURL: MediaStore.url(for: current.moviePath)
            )
            current.exportedAt = .now
            PrototypeStore.save(current)
            stored = current
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

#Preview {
    ContentView()
}
