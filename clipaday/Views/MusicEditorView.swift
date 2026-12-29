import ClipCore
import SwiftUI
import UniformTypeIdentifiers

/// The export's song and its tempo, so clips can change on the beat. Opened from the
/// export screen's Music row; lining the song up happens in the Timeline editor.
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
    @State private var noticeTask: Task<Void, Never>?
    @FocusState private var isEditingBPM: Bool

    var body: some View {
        Form {
            songSection
            if music.song != nil {
                bpmSection
            }
        }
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
        .onAppear { bpmText = Self.bpmString(music.bpm) }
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
                Button("Replace Song", systemImage: "arrow.triangle.2.circlepath") { isChoosingFile = true }
                    .disabled(isImporting)
                Button("Remove Song", systemImage: "trash", role: .destructive) { removeSong() }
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
            Text("Song")
        } footer: {
            if let importError {
                Text(importError)
            } else if music.song == nil {
                Text("Choose an audio file you own, such as an MP3 or M4A, from Files. Songs from Apple Music can't be used.")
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
            clipLength = Tempo.snapped(clipLength, bpm: music.effectiveBPM)
        } catch {
            importError = error.localizedDescription
        }
    }

    private func removeSong() {
        if let song = music.song { MusicLibrary.remove(song) }
        let hadTempo = music.effectiveBPM != nil
        music.removeSong()
        bpmText = ""
        bpmError = nil
        if hadTempo { applyTempoChange(to: nil) }
    }

    // MARK: - Tempo

    private var bpmSection: some View {
        Section {
            HStack {
                Text("BPM")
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
            }
        } header: {
            Text("Tempo")
        } footer: {
            if let bpmError {
                Text(bpmError)
            } else if let lengthNotice {
                Text(lengthNotice).transition(.opacity)
            } else if music.effectiveBPM != nil {
                Text("Clips change in time with the music.")
            } else {
                Text("Add the song's tempo so clips can change on the beat.")
            }
        }
    }

    private var bpmHelp: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("BPM is beats per minute, the speed of the song. Add it and your clips can change in time with the music.")
                .fixedSize(horizontal: false, vertical: true)
            Button("Look up this song's BPM", systemImage: "magnifyingglass") {
                isShowingBPMHelp = false
                lookUpBPM()
            }
            .disabled(music.song == nil)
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
            applyTempoChange(to: music.effectiveBPM)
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
        applyTempoChange(to: bpm)
    }

    /// Moves the clip length onto the new tempo's beats, or back to tenths without one,
    /// and briefly says so.
    private func applyTempoChange(to bpm: Double?) {
        let snapped = Tempo.snapped(clipLength, bpm: bpm)
        let moved = abs(snapped - clipLength) > 0.0005
        clipLength = snapped
        let text = ClipLengthControl.text(snapped, bpm: bpm)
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
