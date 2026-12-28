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
                    Menu("Edit", systemImage: "pencil") {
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
                Button("Take New Photo or Video") {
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
    static func copyNote(for entry: Entry) -> String {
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
                Text("Take a Live Photo or video, or import one.")
            } else {
                Text("Import a photo, video or Live Photo for this day.")
            }
        } actions: {
            if !isImporting {
                if allowedActions.contains(.capture) {
                    Button("Open Camera", systemImage: "camera.fill") { isShowingCamera = true }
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
            try await ImportService(context: modelContext).importItem(item, into: day, replacing: isReplacing)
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

    @Environment(\.modelContext) private var modelContext
    @AppStorage(AppSettings.videoMuted) private var isMuted = false
    /// Counts down without wrapping, so the turn past 0° carries on anticlockwise instead
    /// of spinning the long way round. The entry stores it as clockwise turns modulo 4.
    @State private var turns: Int

    init(entry: Entry) {
        self.entry = entry
        _turns = State(initialValue: entry.quarterTurns)
    }

    @State private var livePhoto: PHLivePhoto?
    @State private var image: UIImage?
    @State private var player: AVQueuePlayer?
    /// Keeps the video looping; playback stops if it's released.
    @State private var looper: AVPlayerLooper?
    @State private var isSaving = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 20) {
            // The clip, its controls and its details stay together in the middle of the
            // page, so the details sit under the picture rather than at the bottom.
            VStack(spacing: 12) {
                controls
                media
                    // Sized to the clip's own shape so the badge sits on the picture, not above it.
                    .aspectRatio(aspectRatio, contentMode: .fit)
                    .clipShape(.rect(cornerRadius: 16))
                details
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 12)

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
        // Follows changes made elsewhere, such as a replace resetting the turn.
        .onChange(of: entry.quarterTurns) { _, new in
            if Self.clockwise(turns) != new { turns = new }
        }
        .onChange(of: isMuted) { player?.isMuted = isMuted }
        .alert(
            "Something went wrong",
            isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }),
            actions: { Button("OK", role: .cancel) {} },
            message: { Text(errorMessage ?? "") }
        )
    }

    private var controls: some View {
        HStack(spacing: 20) {
            Spacer()
            if entry.kind == .video {
                Button(isMuted ? "Turn Sound On" : "Turn Sound Off",
                       systemImage: isMuted ? "speaker.slash" : "speaker.wave.2") {
                    isMuted.toggle()
                }
            }
            Button("Rotate Left", systemImage: "rotate.left") { rotateLeft() }
        }
        .labelStyle(.iconOnly)
        .font(.title3)
        .buttonStyle(.borderless)
    }

    /// Turns the clip a quarter turn anticlockwise for showing and exporting. Saved
    /// straight away, so it's kept across launches. The files aren't touched.
    private func rotateLeft() {
        withAnimation(.snappy) { turns -= 1 }
        entry.quarterTurns = Self.clockwise(turns)
        do {
            try modelContext.save()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private static func clockwise(_ turns: Int) -> Int { ((turns % 4) + 4) % 4 }

    private var aspectRatio: CGFloat? {
        let size = entry.shownSize
        guard size.width > 0, size.height > 0 else { return nil }
        return CGFloat(size.width) / CGFloat(size.height)
    }

    @ViewBuilder
    private var media: some View {
        switch entry.kind {
        case .livePhoto:
            if let livePhoto {
                QuarterTurned(quarterTurns: turns) { LivePhotoPlayer(livePhoto: livePhoto) }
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
                QuarterTurned(quarterTurns: turns) { Image(uiImage: image).resizable().scaledToFit() }
            } else {
                ProgressView()
            }
        case .video:
            if let player {
                // A plain looping view rather than VideoPlayer, whose controls would turn
                // sideways with the clip and fight the swipe between days.
                QuarterTurned(quarterTurns: turns) { LoopingVideoView(player: player) }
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
        looper = nil
        do {
            let mediaURL = try MediaStore.url(for: entry.mediaPath)
            switch entry.kind {
            case .livePhoto:
                guard let path = entry.pairedVideoPath else { throw PhotoLibraryService.SaveError.missingPairedVideo }
                livePhoto = try await LivePhotoLoader.load(stillURL: mediaURL, movieURL: MediaStore.url(for: path))
            case .photo:
                image = ThumbnailService.thumbnail(forImageAt: mediaURL, maxPixelSize: 2048)
            case .video:
                // Opening a day plays its clip straight away and keeps it looping, like the
                // Live Photo does.
                let player = AVQueuePlayer()
                looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: mediaURL))
                player.isMuted = isMuted
                self.player = player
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

/// Shows a player's video filling its bounds, without controls.
private struct LoopingVideoView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerView {
        let view = PlayerView()
        view.playerLayer.videoGravity = .resizeAspect
        return view
    }

    func updateUIView(_ view: PlayerView, context: Context) {
        view.playerLayer.player = player
    }

    final class PlayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        // Safe: layerClass guarantees the backing layer's type.
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}
