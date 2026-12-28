import AVKit
import ClipCore
import PhotosUI
import SwiftData
import SwiftUI

/// One day: its clip if there is one, otherwise the ways to add it.
/// A filled day can have its clip replaced or deleted, always after confirmation.
struct DayView: View {
    let day: DayKey

    @Environment(\.modelContext) private var modelContext
    @Query private var entries: [Entry]
    @State private var pickerItem: PhotosPickerItem?
    @State private var isShowingCamera = false
    @State private var isImporting = false
    @State private var errorMessage: String?
    /// Set once the user has confirmed replacing, so the camera or picker swaps the
    /// clip instead of being refused because the day is filled. It's only read when the
    /// day has a clip, so it isn't cleared when the picker is cancelled: the picker's
    /// selection can arrive after it closes, and clearing it then would refuse the import.
    @State private var isReplacing = false
    @State private var isShowingReplaceOptions = false
    @State private var isShowingReplacePicker = false
    @State private var isShowingDeleteConfirmation = false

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
        .overlay {
            if isImporting {
                ProgressView()
                    .controlSize(.large)
                    .padding(24)
                    .background(.regularMaterial, in: .rect(cornerRadius: 16))
            }
        }
        .navigationTitle(day.startDate(in: .current).formatted(date: .abbreviated, time: .omitted))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if entries.first != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("Options", systemImage: "ellipsis.circle") {
                        if !replacementActions.isEmpty {
                            Button("Replace Clip", systemImage: "arrow.triangle.2.circlepath") {
                                isShowingReplaceOptions = true
                            }
                        }
                        Button("Delete Clip", systemImage: "trash", role: .destructive) {
                            isShowingDeleteConfirmation = true
                        }
                    }
                    .disabled(isImporting)
                }
            }
        }
        .confirmationDialog(
            "Replace this clip?",
            isPresented: $isShowingReplaceOptions,
            titleVisibility: .visible,
            presenting: entries.first
        ) { _ in
            if replacementActions.contains(.capture) {
                Button("Take New Live Photo") {
                    isReplacing = true
                    isShowingCamera = true
                }
            }
            if replacementActions.contains(.importMedia) {
                Button("Choose from Library") {
                    isReplacing = true
                    isShowingReplacePicker = true
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { entry in
            Text("The current clip will be removed once the new one is saved. \(Self.copyNote(for: entry))")
        }
        .confirmationDialog(
            "Delete this clip?",
            isPresented: $isShowingDeleteConfirmation,
            titleVisibility: .visible,
            presenting: entries.first
        ) { entry in
            Button("Delete Clip", role: .destructive) { delete(entry) }
            Button("Cancel", role: .cancel) {}
        } message: { entry in
            Text(Self.copyNote(for: entry))
        }
        .fullScreenCover(isPresented: $isShowingCamera, onDismiss: { isReplacing = false }) {
            CameraScreen(replacing: isReplacing ? entries.first : nil)
        }
        .photosPicker(
            isPresented: $isShowingReplacePicker,
            selection: $pickerItem,
            matching: .any(of: [.images, .videos, .livePhotos]),
            preferredItemEncoding: .current
        )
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

    private var replacementActions: Set<EntryRules.Action> {
        EntryRules.replacementActions(for: day, today: DayKey.today)
    }

    /// Says plainly whether removing the app's copy loses the clip for good.
    private static func copyNote(for entry: Entry) -> String {
        if entry.isOnlyCopy {
            String(localized: "It was taken in the app and hasn't been saved to Photos, so it will be gone for good.")
        } else if entry.origin == .inApp {
            String(localized: "The copy you saved to Photos won't be affected.")
        } else {
            String(localized: "The original in your Photos library won't be affected.")
        }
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
            if !isImporting {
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
            isReplacing = false
            pickerItem = nil
        }
        do {
            let store = EntryStore(context: modelContext)
            let today = DayKey.today
            let existing = try store.entry(for: day)
            // Check first so a filled or future day never leaves an unused file behind.
            if let existing, isReplacing {
                try EntryRules.validateReplacement(.importMedia, for: day, today: today)
                let imported = try await MediaImporter.importItem(item)
                try store.replace(
                    existing,
                    with: .importMedia,
                    today: today,
                    kind: imported.kind,
                    media: imported.media,
                    displaySize: imported.displaySize
                )
            } else {
                try EntryRules.validate(.importMedia, for: day, today: today, isFilled: existing != nil)
                let imported = try await MediaImporter.importItem(item)
                try store.add(
                    .importMedia,
                    day: day,
                    today: today,
                    kind: imported.kind,
                    media: imported.media,
                    displaySize: imported.displaySize
                )
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

extension DayView {
    private func delete(_ entry: Entry) {
        do {
            try EntryStore(context: modelContext).delete(entry)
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
                // Sized to the clip's own shape so the badge sits on the picture, not above it.
                .aspectRatio(aspectRatio, contentMode: .fit)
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

    private var aspectRatio: CGFloat? {
        guard entry.displayWidth > 0, entry.displayHeight > 0 else { return nil }
        return CGFloat(entry.displayWidth) / CGFloat(entry.displayHeight)
    }

    @ViewBuilder
    private var media: some View {
        switch entry.kind {
        case .livePhoto:
            if let livePhoto {
                LivePhotoPlayer(livePhoto: livePhoto)
                    .overlay(alignment: .topLeading) {
                        // Drawn with the system symbol: PHLivePhotoView's badge image can come
                        // back empty, which left no sign the photo was live.
                        Label("LIVE", systemImage: "livephoto")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(.ultraThinMaterial, in: .capsule)
                            .environment(\.colorScheme, .dark)
                            .padding(8)
                            .accessibilityLabel("Live Photo")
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
        // A replaced clip may be a different kind, so drop whatever was shown before.
        livePhoto = nil
        image = nil
        player = nil
        do {
            let mediaURL = try MediaStore.url(for: entry.mediaPath)
            switch entry.kind {
            case .livePhoto:
                guard let path = entry.pairedVideoPath else { throw PhotoLibraryService.SaveError.missingPairedVideo }
                livePhoto = try await LivePhotoLoader.load(stillURL: mediaURL, movieURL: MediaStore.url(for: path))
            case .photo:
                image = ThumbnailService.thumbnail(forImageAt: mediaURL, maxPixelSize: 2048)
            case .video:
                let player = AVPlayer(url: mediaURL)
                self.player = player
                // Opening a day plays its clip straight away, like a Live Photo does.
                player.play()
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
