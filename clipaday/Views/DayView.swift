import AVKit
import ClipCore
import PhotosUI
import SwiftData
import SwiftUI

/// One day: its clip if there is one, otherwise the ways to add it.
struct DayView: View {
    let day: DayKey

    @Environment(\.modelContext) private var modelContext
    @Query private var entries: [Entry]
    @State private var pickerItem: PhotosPickerItem?
    @State private var isShowingCamera = false
    @State private var isImporting = false
    @State private var errorMessage: String?

    init(day: DayKey) {
        self.day = day
        let key = day.string
        _entries = Query(filter: #Predicate<Entry> { $0.day == key })
    }

    var body: some View {
        Group {
            if let entry = entries.first {
                EntryView(entry: entry)
            } else {
                emptyState
            }
        }
        .navigationTitle(day.startDate(in: .current).formatted(date: .abbreviated, time: .omitted))
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: $isShowingCamera) { CameraScreen() }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task { await importItem(item) }
        }
        .alert(
            "Something went wrong",
            isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }),
            actions: { Button("OK", role: .cancel) {} },
            message: { Text(errorMessage ?? "") }
        )
    }

    private var allowedActions: Set<EntryRules.Action> {
        EntryRules.allowedActions(for: day, today: DayKey.today, isFilled: !entries.isEmpty)
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("No Clip Yet", systemImage: "calendar.badge.plus")
        } description: {
            if allowedActions.contains(.capture) {
                Text("Take a Live Photo, or import a photo or video.")
            } else {
                Text("Import a photo, video or Live Photo for this day.")
            }
        } actions: {
            if isImporting {
                ProgressView()
            } else {
                if allowedActions.contains(.capture) {
                    Button("Take Live Photo", systemImage: "camera.fill") { isShowingCamera = true }
                        .buttonStyle(.borderedProminent)
                }
                if allowedActions.contains(.importMedia) {
                    PhotosPicker(
                        selection: $pickerItem,
                        matching: .any(of: [.images, .videos, .livePhotos]),
                        // Keep originals as they are; `.automatic` may convert HEIC to JPEG.
                        preferredItemEncoding: .current
                    ) {
                        Label("Import", systemImage: "photo.on.rectangle")
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    private func importItem(_ item: PhotosPickerItem) async {
        isImporting = true
        defer {
            isImporting = false
            pickerItem = nil
        }
        do {
            let store = EntryStore(context: modelContext)
            let today = DayKey.today
            // Check first so a filled or future day never leaves an unused file behind.
            try EntryRules.validate(.importMedia, for: day, today: today, isFilled: store.entry(for: day) != nil)

            let imported = try await MediaImporter.importItem(item)
            try store.add(
                .importMedia,
                day: day,
                today: today,
                kind: imported.kind,
                media: imported.media,
                displaySize: imported.displaySize
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Plays or shows an entry, and offers to save in-app media to Photos.
private struct EntryView: View {
    let entry: Entry

    @State private var livePhoto: PHLivePhoto?
    @State private var image: UIImage?
    @State private var player: AVPlayer?
    @State private var isSaving = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 20) {
            media
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            details

            // Imported media is already in the camera roll, so only in-app media is offered.
            if entry.origin == .inApp {
                Button {
                    Task { await saveToPhotos() }
                } label: {
                    Label("Save to Photos", systemImage: "square.and.arrow.down")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(isSaving)
            }
        }
        .padding()
        .task(id: entry.mediaPath) { await load() }
        .alert(
            "Something went wrong",
            isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }),
            actions: { Button("OK", role: .cancel) {} },
            message: { Text(errorMessage ?? "") }
        )
    }

    @ViewBuilder
    private var media: some View {
        switch entry.kind {
        case .livePhoto:
            if let livePhoto {
                LivePhotoPlayer(livePhoto: livePhoto)
                    .overlay(alignment: .topLeading) {
                        Image(uiImage: PHLivePhotoView.livePhotoBadgeImage(options: .overContent))
                            .padding(12)
                    }
            } else {
                ProgressView()
            }
        case .photo:
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                ProgressView()
            }
        case .video:
            if let player {
                VideoPlayer(player: player)
            } else {
                ProgressView()
            }
        }
    }

    private var details: some View {
        VStack(spacing: 4) {
            Text(entry.origin == .inApp ? "Taken in the app" : "Imported")
                .font(.subheadline)
            if let exportedAt = entry.exportedAt {
                Label("Saved to Photos \(exportedAt.formatted(date: .abbreviated, time: .shortened))",
                      systemImage: "checkmark.circle.fill")
                    .font(.footnote)
            }
        }
        .foregroundStyle(.secondary)
    }

    private func load() async {
        do {
            let mediaURL = try MediaStore.url(for: entry.mediaPath)
            switch entry.kind {
            case .livePhoto:
                guard let path = entry.pairedVideoPath else { throw PhotoLibraryService.SaveError.missingPairedVideo }
                livePhoto = try await LivePhotoLoader.load(stillURL: mediaURL, movieURL: MediaStore.url(for: path))
            case .photo:
                image = ThumbnailService.thumbnail(forImageAt: mediaURL, maxPixelSize: 2048)
            case .video:
                player = AVPlayer(url: mediaURL)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func saveToPhotos() async {
        isSaving = true
        defer { isSaving = false }
        do {
            try await PhotoLibraryService.save(
                kind: entry.kind,
                mediaURL: MediaStore.url(for: entry.mediaPath),
                pairedVideoURL: entry.pairedVideoPath.map(MediaStore.url(for:))
            )
            entry.exportedAt = .now
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
