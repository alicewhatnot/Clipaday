import AVFoundation
import ClipCore
import SwiftUI
import UniformTypeIdentifiers

/// The export's song, its tempo (so clips can change on the beat) and its fades. The song
/// is one of the user's own files or a built-in one, which can be listened to first.
/// Opened from the export screen's Music row; lining the song up happens in the Timeline.
struct MusicEditorView: View {
    @Binding var music: MusicSettings
    /// Shared with the export screen's slider; a new tempo moves it onto the beat.
    @Binding var clipLength: Double

    @State private var isChoosingFile = false
    @State private var isImporting = false
    @State private var importError: String?
    @State private var bpmText = ""
    @State private var bpmError: String?
    @State private var isShowingBPMHelp = false
    @Environment(\.openURL) private var openURL
    /// A short note when the clip length moved to fit a new tempo.
    @State private var lengthNotice: String?
    /// How choosing a built-in song changed the clip length, said in the Tempo footer
    /// alongside why, rather than as a notice that comes and goes.
    @State private var builtInLengthChange: String?
    @State private var noticeTask: Task<Void, Never>?
    @FocusState private var isEditingBPM: Bool
    @State private var isConfirmingRemove = false
    @State private var preview = SongPreview()

    var body: some View {
        Form {
            songSection
            if music.song == nil {
                builtInSection
            } else {
                bpmSection
                fadeSection
            }
        }
        .alert("Remove Song?", isPresented: $isConfirmingRemove) {
            Button("Remove", role: .destructive, action: removeSong)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You can choose another song afterwards.")
        }
        .onDisappear { preview.stop() }
        #if DEBUG
        // Testing aid: `-chooseBuiltIn Rock` picks that built-in song here, as a tap would.
        .task {
            guard DebugLaunch.once("musicEditor"),
                  let name = UserDefaults.standard.string(forKey: "chooseBuiltIn"),
                  let builtIn = MusicLibrary.builtInSongs.first(where: { $0.name == name }) else { return }
            try? await Task.sleep(for: .seconds(1))
            chooseBuiltIn(builtIn)
        }
        #endif
        .canvasFormBackground()
        .fileImporter(isPresented: $isChoosingFile, allowedContentTypes: [.audio]) { result in
            switch result {
            case .success(let url): Task { await importSong(url) }
            case .failure(let error): importError = error.localizedDescription
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { isEditingBPM = false }
            }
        }
        .onAppear { bpmText = Self.bpmString(music.effectiveBPM) }
        .onChange(of: isEditingBPM) { _, editing in
            if !editing { commitBPM() }
        }
        .animation(.snappy, value: lengthNotice)
    }

    // MARK: - Song

    private var songSection: some View {
        Section {
            if let song = music.song {
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.displayTitle).font(.headline)
                    if let artist = song.artist {
                        Text(artist).foregroundStyle(.secondary)
                    }
                    Text(Duration.seconds(song.duration).formatted(.time(pattern: .minuteSecond)))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .accessibilityElement(children: .combine)
                Button("Remove Song", systemImage: "trash", role: .destructive) { isConfirmingRemove = true }
                    .disabled(isImporting)
            } else {
                Button {
                    isChoosingFile = true
                } label: {
                    Label("Add Your Own Song", systemImage: "music.note.list")
                }
                .disabled(isImporting)
            }
            if isImporting {
                HStack {
                    ProgressView()
                    Text("Adding song…").foregroundStyle(.secondary)
                }
            }
        } header: {
            Text(music.song == nil ? "Your Own Song" : "Song")
        } footer: {
            if let importError {
                Text(importError)
            } else if music.song == nil {
                Text("Choose an audio file you own, such as an MP3 or M4A, from Files.")
            }
        }
    }

    private func importSong(_ url: URL) async {
        isImporting = true
        importError = nil
        defer { isImporting = false }
        do {
            let song = try await MusicLibrary.importSong(from: url)
            if let old = music.song { MusicLibrary.remove(old) }
            music.setSong(song)
            bpmText = ""
            bpmError = nil
            // A tempo from the old song no longer applies, so lengths go back to tenths.
            clipLength = music.clipLengthAfterTempoChange(clipLength)
        } catch {
            importError = error.localizedDescription
        }
    }

    // MARK: - Built-in songs

    /// The app's own songs, each with a play button to listen first. Tapping a song uses it.
    private var builtInSection: some View {
        Section {
            ForEach(MusicLibrary.builtInSongs) { builtIn in
                let isPlaying = preview.playingID == builtIn.id
                HStack(spacing: 12) {
                    Button(isPlaying ? "Pause \(builtIn.name)" : "Play \(builtIn.name)",
                           systemImage: isPlaying ? "pause.circle.fill" : "play.circle.fill") {
                        preview.toggle(builtIn)
                    }
                    .labelStyle(.iconOnly)
                    .font(.title2)
                    .foregroundStyle(.tint)
                    .contentTransition(.symbolEffect(.replace))
                    .buttonStyle(.borderless)
                    Button {
                        chooseBuiltIn(builtIn)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(builtIn.name).foregroundStyle(.primary)
                                Text(Duration.seconds(builtIn.duration).formatted(.time(pattern: .minuteSecond)))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            Spacer()
                            Text("\(Self.bpmString(builtIn.bpm)) BPM")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                            Image(systemName: "plus.circle")
                                .foregroundStyle(.tint)
                        }
                        .contentShape(.rect)
                    }
                    // Plain, so the name reads as text rather than taking the tint.
                    .buttonStyle(.plain)
                    .accessibilityLabel("Use \(builtIn.name), \(Duration.seconds(builtIn.duration).formatted(.units(allowed: [.minutes, .seconds], width: .wide))), \(Self.bpmString(builtIn.bpm)) BPM")
                }
            }
        } header: {
            VStack(alignment: .leading, spacing: 4) {
                Text("Built-in Songs")
                Text("Their length doesn't matter much: they loop easily to cover a video of any length.")
                    .font(.footnote)
                    .textCase(nil)
            }
        } footer: {
            Text("Tap play to listen, or tap a song to use it.")
        }
        .sensoryFeedback(.selection, trigger: preview.playingID)
    }

    private func chooseBuiltIn(_ builtIn: BuiltInSong) {
        preview.stop()
        if let old = music.song { MusicLibrary.remove(old) }
        let oldLength = clipLength
        let oldBPM = music.clipsInSeconds ? nil : music.effectiveBPM
        music.setSong(builtIn.song)
        bpmText = Self.bpmString(builtIn.bpm)
        bpmError = nil
        noticeTask?.cancel()
        lengthNotice = nil
        let newLength = music.clipLengthAfterTempoChange(clipLength)
        clipLength = newLength
        let old = ClipLengthControl.text(oldLength, bpm: oldBPM, halfBeats: true)
        let new = ClipLengthControl.text(newLength, bpm: music.clipsInSeconds ? nil : music.effectiveBPM, halfBeats: true)
        builtInLengthChange = old == new
            ? String(localized: "Clip length stays at \(new).")
            : String(localized: "Clip length changed from \(old) to \(new).")
    }

    // MARK: - Fades

    /// How the song fades in where it starts and out where it stops: in beats with a
    /// tempo, seconds without.
    private var fadeSection: some View {
        Section {
            fadePicker("Fade In", selection: $music.songFadeIn)
            fadePicker("Fade Out", selection: $music.songFadeOut)
        } header: {
            Text("Fades")
        } footer: {
            Text("The music fades in where it starts and out where it stops.")
        }
        .sensoryFeedback(.selection, trigger: music.songFadeIn)
        .sensoryFeedback(.selection, trigger: music.songFadeOut)
    }

    private func fadePicker(_ title: LocalizedStringKey, selection: Binding<FadeOption>) -> some View {
        Picker(title, selection: selection) {
            ForEach(MusicSettings.songFadeChoices(bpm: music.effectiveBPM), id: \.self) { option in
                Text(BookendEditorView.title(option)).tag(option)
            }
        }
    }

    private func removeSong() {
        if let song = music.song { MusicLibrary.remove(song) }
        let hadTempo = music.effectiveBPM != nil
        music.removeSong()
        bpmText = ""
        bpmError = nil
        if hadTempo { applyTempoChange() }
        builtInLengthChange = nil
    }

    // MARK: - Tempo

    private var bpmSection: some View {
        Section {
            HStack {
                // A built-in song's tempo is free; one for the user's own song is Plus.
                if music.song?.isBuiltIn == true { Text("BPM") } else { PlusLabel("BPM") }
                Button("What is BPM?", systemImage: "questionmark.circle") { isShowingBPMHelp = true }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .popover(isPresented: $isShowingBPMHelp) { bpmHelp }
                TextField("Optional", text: $bpmText)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .focused($isEditingBPM)
                    .onSubmit(commitBPM)
                    .accessibilityLabel("Beats per minute")
                    // A built-in song's tempo is known, so it's shown but can't be changed.
                    .disabled(music.song?.isBuiltIn == true)
                    .foregroundStyle(music.song?.isBuiltIn == true ? .secondary : .primary)
            }
        } header: {
            Text("Tempo")
        } footer: {
            if let bpmError {
                Text(bpmError)
            } else if let lengthNotice {
                Text(lengthNotice).transition(.opacity)
            } else if music.song?.isBuiltIn == true {
                if music.clipsInSeconds {
                    Text("Built-in songs come with their tempo. Clip length is in seconds, so clips won't change in time with the music.")
                } else {
                    Text("Built-in songs come with their tempo, so clips change in time with the music. \(builtInLengthChange ?? String(localized: "Clip Length can be set in beats or seconds."))")
                }
            } else if music.effectiveBPM != nil, !PlusStore.shared.isUnlocked {
                Text("\(Image(systemName: PlusMark.symbol)) A tempo for your own song is part of Plus. Try it in the preview, but exporting with it needs Plus. Built-in songs keep their tempo for free.")
            } else if music.effectiveBPM != nil {
                Text("Clips change in time with the music. Clip Length can be set in beats or seconds.")
            } else {
                Text("Add the song's tempo so clips can change on the beat.")
            }
        }
    }

    private var bpmHelp: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("BPM is beats per minute, the speed of the song. Add it and your clips can change in time with the music.")
                .fixedSize(horizontal: false, vertical: true)
            if music.song?.isBuiltIn != true {
                Button("Look up this song's BPM", systemImage: "magnifyingglass") {
                    isShowingBPMHelp = false
                    lookUpBPM()
                }
                .disabled(music.song == nil)
            }
        }
        .padding()
        .frame(idealWidth: 300)
        .presentationCompactAdaptation(.popover)
    }

    /// A web search for the song's tempo, by title and artist or its tidied file name,
    /// with the search engine chosen in Safari's settings (`x-web-search`). If that can't
    /// be opened, the same search on the web, in the default browser.
    private func lookUpBPM() {
        guard let query = music.song?.bpmSearchQuery else { return }
        // The whole query string is the search, with no parameter name.
        let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&=+?"))) ?? ""
        var web = URLComponents(string: "https://duckduckgo.com/")
        web?.queryItems = [URLQueryItem(name: "q", value: query)]
        guard let searchURL = URL(string: "x-web-search://?\(encoded)") else { return }
        openURL(searchURL) { accepted in
            if !accepted, let webURL = web?.url { openURL(webURL) }
        }
    }

    private func commitBPM() {
        let trimmed = bpmText.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            bpmError = nil
            guard music.bpm != nil else { return }
            let old = music.effectiveBPM
            music.bpm = nil
            music.tempoChanged(from: old)
            applyTempoChange()
            return
        }
        guard let bpm = Tempo.parseBPM(trimmed) else {
            bpmError = String(localized: "Enter a tempo between 20 and 300 BPM.")
            return
        }
        bpmError = nil
        bpmText = Self.bpmString(bpm)
        guard bpm != music.bpm else { return }
        let old = music.effectiveBPM
        music.bpm = bpm
        music.tempoChanged(from: old)
        applyTempoChange()
    }

    /// Moves the clip length onto the new tempo's beats, or back to tenths without one,
    /// and briefly says so.
    private func applyTempoChange() {
        let snapped = music.clipLengthAfterTempoChange(clipLength)
        let moved = abs(snapped - clipLength) > 0.0005
        clipLength = snapped
        // Kept in seconds, the length doesn't follow the tempo, so there's nothing to say.
        guard !music.clipsInSeconds else { return }
        let bpm = music.effectiveBPM
        let text = ClipLengthControl.text(snapped, bpm: bpm, halfBeats: true)
        let notice = bpm == nil
            ? String(localized: "Clip length rounded to \(text).")
            : (moved ? String(localized: "Clip length moved to \(text) to fit the beat.") : String(localized: "Clip length is \(text), on the beat."))
        noticeTask?.cancel()
        lengthNotice = notice
        noticeTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            lengthNotice = nil
        }
    }

    private static func bpmString(_ bpm: Double?) -> String {
        bpm?.formatted(.number.precision(.fractionLength(0...2)).grouping(.never)) ?? ""
    }
}

/// Plays a built-in song so it can be heard before it's chosen. One at a time.
@MainActor @Observable
final class SongPreview {
    private(set) var playingID: String?
    @ObservationIgnored private let player = AVPlayer()
    @ObservationIgnored private var endObserver: NSObjectProtocol?

    init() {
        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, (note.object as? AVPlayerItem) === self.player.currentItem else { return }
                self.playingID = nil
            }
        }
    }

    func toggle(_ song: BuiltInSong) {
        if playingID == song.id {
            stop()
            return
        }
        guard let url = try? MusicLibrary.url(for: song.song) else { return }
        // Listening is something the user started, so it plays with the silent switch on.
        AudioSessionService.useForPlayback()
        player.replaceCurrentItem(with: AVPlayerItem(url: url))
        player.play()
        playingID = song.id
    }

    func stop() {
        player.pause()
        playingID = nil
    }
}
