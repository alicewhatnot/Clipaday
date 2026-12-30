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
    /// The system picker, when "Browse All Photos" is chosen in the day's own picker.
    @State private var isShowingReplacePicker = false
    /// Photos from around this day, which opens first when importing or replacing.
    @State private var isShowingDayPicker = false
    @State private var isShowingDeleteConfirmation = false
    /// Which clip is shown when sync has left more than one for this day.
    @State private var shownIndex = 0
    @State private var isConfirmingKeep = false

    init(day: DayKey) {
        self.day = day
        let key = day.string
        _entries = Query(filter: #Predicate<Entry> { $0.day == key }, sort: Entry.preferredOrder)
    }

    var body: some View {
        Group {
            if let entry = shownEntry {
                VStack(spacing: 0) {
                    if entries.count > 1 {
                        duplicateBanner
                    }
                    EntryView(entry: entry)
                        .id(entry.persistentModelID)
                }
            } else {
                emptyState
                    .daySwipeArea()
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
            if shownEntry != nil {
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
        .alert(
            "Replace this clip?",
            isPresented: $isShowingReplaceOptions,
            presenting: shownEntry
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
                    isShowingDayPicker = true
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { entry in
            Text("The current clip will be removed once the new one is saved. \(Self.copyNote(for: entry))")
        }
        .alert(
            "Delete this clip?",
            isPresented: $isShowingDeleteConfirmation,
            presenting: shownEntry
        ) { entry in
            Button("Delete Clip", role: .destructive) { delete(entry) }
            Button("Cancel", role: .cancel) {}
        } message: { entry in
            Text(Self.copyNote(for: entry))
        }
        .fullScreenCover(isPresented: $isShowingCamera, onDismiss: { isReplacing = false }) {
            CameraScreen(replacing: isReplacing ? shownEntry : nil)
        }
        #if DEBUG
        // `-openDay … -openDayPicker YES` opens the day's photo picker, for screenshots.
        .onAppear {
            if UserDefaults.standard.bool(forKey: "openDayPicker"), DebugLaunch.once("dayPicker") {
                isShowingDayPicker = true
            }
        }
        #endif
        .sheet(isPresented: $isShowingDayPicker, onDismiss: {
            // Cancelled: forget that this was a replacement, unless the system picker is next.
            if !isShowingReplacePicker && !isImporting { isReplacing = false }
        }) {
            DayPhotoPicker(day: day) { choice in
                switch choice {
                case .asset(let identifier):
                    Task { await importAsset(identifier) }
                case .browseAll:
                    // After the sheet has gone, as one sheet can't open over a closing one.
                    Task {
                        try? await Task.sleep(for: .milliseconds(500))
                        isShowingReplacePicker = true
                    }
                }
            }
        }
        .photosPicker(
            isPresented: $isShowingReplacePicker,
            selection: $pickerItem,
            matching: .any(of: [.images, .videos, .livePhotos]),
            preferredItemEncoding: .current,
            // Names the library item, so it can be kept as a reference rather than copied.
            photoLibrary: .shared()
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

    /// The clip on screen: the preferred one, unless the user is comparing duplicates.
    private var shownEntry: Entry? {
        entries.isEmpty ? nil : entries[min(shownIndex, entries.count - 1)]
    }

    /// Two devices each added a clip for this day before syncing. The user picks which to
    /// keep; the others are deleted only after they confirm.
    private var duplicateBanner: some View {
        VStack(spacing: 10) {
            Text("This day has \(entries.count) clips, added on different devices before they synced. Choose one to keep.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Picker("Clip", selection: $shownIndex) {
                ForEach(entries.indices, id: \.self) { index in
                    Text("Clip \(index + 1)").tag(index)
                }
            }
            .pickerStyle(.segmented)
            Button("Keep This Clip") { isConfirmingKeep = true }
                .buttonStyle(.bordered)
        }
        .padding(.horizontal)
        .padding(.top, 8)
        .alert(
            "Keep this clip?",
            isPresented: $isConfirmingKeep,
            presenting: shownEntry
        ) { keep in
            Button("Delete the Others", role: .destructive) { keepOnly(keep) }
            Button("Cancel", role: .cancel) {}
        } message: { keep in
            Text(entries.filter { $0 != keep }.map { Self.copyNote(for: $0) }.joined(separator: " "))
        }
    }

    private func keepOnly(_ keep: Entry) {
        let store = EntryStore(context: modelContext)
        do {
            for entry in entries where entry != keep {
                try store.delete(entry)
            }
            shownIndex = 0
        } catch {
            errorMessage = error.localizedDescription
        }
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
                    Button("Import", systemImage: "photo.on.rectangle") { isShowingDayPicker = true }
                        .buttonStyle(.bordered)
                }
            }
        }
    }

    private func importAsset(_ identifier: String) async {
        isImporting = true
        defer {
            isImporting = false
            isReplacing = false
        }
        do {
            try await ImportService(context: modelContext).importAsset(withIdentifier: identifier, into: day, replacing: isReplacing)
        } catch {
            errorMessage = error.localizedDescription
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
    /// With Reduce Motion on, clips open paused and play from a button.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPaused = false
    /// Keeps the video looping; playback stops if it's released.
    @State private var looper: AVPlayerLooper?
    @State private var isSaving = false
    @State private var errorMessage: String?
    /// The volume when the slider was picked up, restored on unmute if it's dragged to zero.
    @State private var volumeAtDragStart: Double?
    /// The movie's length, for choosing the moment. Nil for photos and until read.
    @State private var clipDuration: Double?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // At accessibility text sizes the page scrolls, so the clip keeps its size.
        ScrollsWhen(dynamicTypeSize.isAccessibilitySize) {
        VStack(spacing: 20) {
            // At the top, so it's read before anything is changed: this page's settings
            // aren't just for viewing here.
            Text(entry.kind == .photo
                 ? "Changes made here, like rotation, are used in your exported videos."
                 : "Changes made here, including sound, rotation and the moment, are used in your exported videos.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 400)

            // The clip, its controls and its details stay together in the middle of the
            // page, so the details sit under the picture rather than at the bottom.
            VStack(spacing: 8) {
                rotateButton
                    .frame(maxWidth: .infinity, alignment: .trailing)
                media
                    // Sized to the clip's own shape so the badge sits on the picture, not above it.
                    .aspectRatio(aspectRatio, contentMode: .fit)
                    .clipShape(.rect(cornerRadius: 16))
                    .daySwipeArea()
                if entry.hasAudio == true {
                    soundControl
                } else if entry.hasAudio == false, entry.kind != .photo {
                    // Said plainly, so a silent clip isn't mistaken for a broken sound control.
                    Label("No sound was recorded with this clip", systemImage: "speaker.slash")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if entry.kind != .photo, let clipDuration {
                    momentControl(duration: clipDuration)
                }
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
        }
        // Reloads when choosing the moment is turned on or off: a Live Photo then plays in
        // a player, which can show the chosen moment.
        .task(id: "\(entry.mediaPath)#\(entry.momentStart != nil)") { await load() }
        // Follows changes made elsewhere, such as a replace resetting the turn.
        .onChange(of: entry.quarterTurns) { _, new in
            if Self.clockwise(turns) != new { turns = new }
        }
        // Heard straight away, including while the slider is being dragged.
        .onChange(of: entry.soundLevel) { applySound() }

        .alert(
            "Something went wrong",
            isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }),
            actions: { Button("OK", role: .cancel) {} },
            message: { Text(errorMessage ?? "") }
        )
    }

    /// Just above the picture's top right. A bare icon in the primary colour: black in
    /// light mode, white in dark. The padding keeps the tap target comfortable.
    private var rotateButton: some View {
        Button("Rotate Left", systemImage: "rotate.left") { rotateLeft() }
            .labelStyle(.iconOnly)
            .font(.title3)
            .foregroundStyle(.primary)
            .buttonStyle(.borderless)
            .padding(6)
            .contentShape(.rect)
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

    /// Mute and volume for this clip. Saved on the entry and used wherever it plays with
    /// sound, including exports; the file itself isn't changed.
    private var soundControl: some View {
        let level = entry.soundLevel
        return HStack(spacing: 12) {
            Button(level.isMuted ? "Unmute" : "Mute",
                   systemImage: level.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill") {
                var new = entry.soundLevel
                new.toggleMute()
                entry.soundLevel = new
                saveSound()
                if !new.isMuted { listenOnPurpose() }
            }
            .labelStyle(.iconOnly)
            .font(.title3)
            .contentTransition(.symbolEffect(.replace))
            .frame(width: 32, height: 32)
            .buttonStyle(.borderless)
            .sensoryFeedback(.selection, trigger: level.isMuted)

            // Kept on screen while dragging, so dragging to zero (which mutes) doesn't
            // pull the slider away mid-gesture.
            if !level.isMuted || volumeAtDragStart != nil {
                Slider(value: volumeBinding, in: 0...1) { editing in
                    if editing {
                        volumeAtDragStart = entry.soundVolume
                        listenOnPurpose()
                    } else {
                        volumeAtDragStart = nil
                        saveSound()
                    }
                }
                .accessibilityLabel("Clip Volume")
                .accessibilityValue(level.effective.formatted(.percent.precision(.fractionLength(0))))
            } else {
                Text("Muted")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
            }
        }
        .frame(maxWidth: 400)
        .padding(.horizontal, 4)
        .animation(.snappy, value: level.isMuted)
    }

    // MARK: - Choose the moment

    /// A switch to choose where the clip's stretch starts in exports, rather than its
    /// middle. On, it starts at 0:00 until the playhead is moved.
    private func momentControl(duration: Double) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Choose the Moment", isOn: Binding(
                get: { entry.momentStart != nil },
                set: { isOn in
                    entry.momentStart = isOn ? 0 : nil
                    saveSound()
                }
            ))
            .font(.subheadline)
            .sensoryFeedback(.selection, trigger: entry.momentStart != nil)
            if entry.momentStart != nil {
                MomentPicker(
                    duration: duration,
                    start: Binding(get: { entry.momentStart ?? 0 }, set: { entry.momentStart = $0 }),
                    onScrub: { time in
                        player?.pause()
                        player?.seek(to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
                    },
                    onScrubEnded: {
                        saveSound()
                        if !isPaused { player?.play() }
                    }
                )
                Text("Move the playhead to where this clip should start in your video.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Text("Exports use the middle of the clip.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: 400)
        .padding(.horizontal, 4)
        .animation(.snappy, value: entry.momentStart != nil)
    }

    private var volumeBinding: Binding<Double> {
        Binding {
            entry.isSoundMuted ? 0 : entry.soundVolume
        } set: { value in
            var new = entry.soundLevel
            new.slide(to: value, restoring: volumeAtDragStart ?? entry.soundVolume)
            entry.soundLevel = new
        }
    }

    /// The clip autoplays through `.ambient`, which follows the silent switch. Once the
    /// user reaches for its sound, they want to hear it, so it plays through `.playback`
    /// like any media player, silent switch or not.
    private func listenOnPurpose() {
        AudioSessionService.useForPlayback()
    }

    private func saveSound() {
        do {
            try modelContext.save()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// The player follows the saved level. Clips without sound stay silent.
    private func applySound() {
        guard let player else { return }
        let level = entry.hasAudio == true ? entry.soundLevel.effective : 0
        player.volume = Float(level)
        player.isMuted = level == 0
    }

    private var aspectRatio: CGFloat? {
        let size = entry.shownSize
        guard size.width > 0, size.height > 0 else { return nil }
        return CGFloat(size.width) / CGFloat(size.height)
    }

    @ViewBuilder
    private var media: some View {
        switch entry.kind {
        case .livePhoto:
            if player != nil || livePhoto != nil {
                Group {
                    if let player {
                        // With sound, the paired movie plays in a player so its volume
                        // can be set; PHLivePhotoView can only mute.
                        QuarterTurned(quarterTurns: turns) { LoopingVideoView(player: player) }
                    } else if let livePhoto {
                        QuarterTurned(quarterTurns: turns) { LivePhotoPlayer(livePhoto: livePhoto, autoplays: !reduceMotion) }
                    }
                }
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
                    .overlay(alignment: .bottomTrailing) { playButton }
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
                    .overlay(alignment: .bottomTrailing) { playButton }
            } else {
                ProgressView()
            }
        }
    }

    /// Play and pause, shown only with Reduce Motion on, where clips don't play by themselves.
    @ViewBuilder
    private var playButton: some View {
        if reduceMotion, let player {
            Button(isPaused ? "Play" : "Pause", systemImage: isPaused ? "play.fill" : "pause.fill") {
                if isPaused { player.play() } else { player.pause() }
                isPaused.toggle()
            }
            .labelStyle(.iconOnly)
            .font(.body.weight(.semibold))
            .foregroundStyle(.white)
            .frame(width: 44, height: 44)
            .background(.ultraThinMaterial, in: .circle)
            .environment(\.colorScheme, .dark)
            .padding(8)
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
            let pairedURL = try entry.pairedVideoPath.map(MediaStore.url(for:))
            await MediaStore.download([mediaURL, pairedURL].compactMap { $0 })
            if PhotoLibraryMedia.isReference(entry.mediaPath), !FileManager.default.fileExists(atPath: mediaURL.path) {
                throw PhotoLibraryMedia.UnreachableError()
            }
            // Checked here for clips the launch scan skipped, such as ones only in iCloud.
            if entry.hasAudio == nil, let path = entry.soundPath,
               let hasAudio = await MediaInspector.hasAudio(at: try MediaStore.url(for: path)) {
                entry.hasAudio = hasAudio
                saveSound()
            }
            // Heard straight away, silent switch or not, without stopping the user's music.
            if entry.hasAudio == true { AudioSessionService.useForDayClip() }
            switch entry.kind {
            case .livePhoto:
                guard let path = entry.pairedVideoPath else { throw PhotoLibraryService.SaveError.missingPairedVideo }
                let movieURL = try MediaStore.url(for: path)
                clipDuration = await MediaInspector.duration(of: movieURL)
                if entry.hasAudio == true || entry.momentStart != nil {
                    startLooping(movieURL)
                } else {
                    livePhoto = try await LivePhotoLoader.load(stillURL: mediaURL, movieURL: movieURL)
                }
            case .photo:
                image = ThumbnailService.thumbnail(forImageAt: mediaURL, maxPixelSize: 2048)
            case .video:
                // Opening a day plays its clip straight away and keeps it looping, like the
                // Live Photo does.
                clipDuration = await MediaInspector.duration(of: mediaURL)
                startLooping(mediaURL)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func startLooping(_ url: URL) {
        let player = AVQueuePlayer()
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
        self.player = player
        applySound()
        // With Reduce Motion on it waits on its first frame for the play button.
        isPaused = reduceMotion
        if !reduceMotion { player.play() }
    }

    private func saveToPhotos() async {
        isSaving = true
        defer { isSaving = false }
        do {
            let mediaURL = try MediaStore.url(for: entry.mediaPath)
            let pairedURL = try entry.pairedVideoPath.map(MediaStore.url(for:))
            await MediaStore.download([mediaURL, pairedURL].compactMap { $0 })
            try await PhotoLibraryService.save(kind: entry.kind, mediaURL: mediaURL, pairedVideoURL: pairedURL)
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
