import AVFoundation
import MainFrame
import CoreImage
import CryptoKit
import os
import Synchronization
import SwiftUI

/// One day's clip, as the exporter needs it. Built on the main actor from an `Entry`.
nonisolated struct ExportItem: Sendable {
    let day: DayKey
    let kind: MediaKind
    let mediaPath: String
    let mediaURL: URL
    let pairedVideoURL: URL?
    /// The user's own rotation, in clockwise quarter turns.
    var quarterTurns = 0
    /// The date drawn on this clip, if timestamps are on.
    var caption: Caption?
    /// The clip's own sound level, from its day page.
    var sound: SoundLevel = .full
    /// False when the clip is known to have no sound track, so none is read.
    var hasAudio = true
    /// The moment chosen on the day page, or nil for the middle. Never set for a photo.
    var momentStart: Double?

    /// The files the clip is read from.
    var files: [URL] { [mediaURL, pairedVideoURL].compactMap { $0 } }

    /// The file holding the clip's sound, if it can have any.
    var soundURL: URL? {
        switch kind {
        case .photo: nil
        case .livePhoto: pairedVideoURL
        case .video: mediaURL
        }
    }
}

/// Everything about how the finished video sounds and where its clips sit in time, on
/// top of `ExportSettings`. The same plan drives the export and the music preview.
nonisolated struct SoundPlan: Sendable {
    /// When the first clip starts, in seconds. Black before it.
    var clipsStart: Double = 0
    /// The level for every clip's own sound in this video, times each clip's own.
    var clipSound: SoundLevel = .full
    var music: MusicPlacement?
    /// Seconds of black after the last clip, with the music carrying on.
    var endPadding: Double = 0

    /// Where the Opening, Ending and black sit. Nil lays out plain black from `clipsStart`
    /// and `endPadding`.
    var composed: ExportComposer.Result?
}

/// A song placed against the video.
nonisolated struct MusicPlacement: Sendable {
    let url: URL
    /// Where the song's beginning sits in the video, in seconds. Negative when its
    /// start is cut off; positive when it starts later.
    var offset: Double
    /// The song's level in the mix.
    var volume: Float = 1
    /// Seconds it fades in from 0:00, and out to the End line, with the Opening and Ending.
    var fadeIn: Double = 0
    var fadeOut: Double = 0
    /// Its own fades, in where it starts and out where it stops.
    var songFadeIn: Double = 0
    var songFadeOut: Double = 0
    /// Repeats to the End line, each repeat fading into the next over `crossfade` seconds.
    var loops = false
    var crossfade: Double = 0
}

extension MusicPlacement {
    /// The export's song as placed, faded and looped, or nil without one. The export, its
    /// preview and the Timeline all use this, so they sound the same.
    init?(music: MusicSettings, composed: ExportComposer.Result) {
        guard let song = music.song, let url = try? MusicLibrary.url(for: song) else { return nil }
        self.init(
            url: url, offset: music.songOffset, volume: Float(music.musicSound.effective),
            fadeIn: composed.musicFadeIn, fadeOut: composed.musicFadeOut,
            songFadeIn: music.songFadeInSeconds, songFadeOut: music.songFadeOutSeconds,
            loops: music.loopsSong(forVideoEnd: Double(composed.totalFrames) / Double(ExportSettings.framesPerSecond)),
            crossfade: music.loopFadeSeconds
        )
    }
}

/// The date drawn on a clip: an optional year line, then the day (with its month if on).
nonisolated struct Caption: Hashable, Sendable {
    let top: String?
    let day: String?

    var lines: [String] { [top, day].compactMap(\.self) }

    init?(day key: DayKey, settings: TimestampSettings) {
        guard settings.isShown else { return nil }
        top = settings.yearLine(for: key)
        day = settings.dateLine(for: key)
    }
}

extension ExportService {
    /// The length of an item's moving part, or nil for a still or a file that's only in
    /// iCloud (reading it would download it just to warn about it).
    static func movingDuration(of item: ExportItem) async -> Double? {
        guard let url = movieURL(of: item), MediaStore.isOnDevice(url) else { return nil }
        return await MediaDurations.shared.durations(of: [url])[url]
    }

    /// The shortest moving clip among `items`, read several at a time and remembered.
    @concurrent
    static func shortestMovingDuration(of items: [ExportItem]) async -> Double? {
        let urls = items.compactMap(movieURL(of:)).filter(MediaStore.isOnDevice)
        return await MediaDurations.shared.durations(of: urls).values.min()
    }

    private static func movieURL(of item: ExportItem) -> URL? {
        switch item.kind {
        case .photo: nil
        case .livePhoto: item.pairedVideoURL
        case .video: item.mediaURL
        }
    }
}

/// Turns a range of entries into one video.
///
/// Each entry is first rendered to a standard segment (the ratio's size, 30fps, SDR) and
/// cached under a key that covers the clip and every setting that affects it, so
/// re-exporting after a small change only renders what changed. The segments are then
/// joined. Originals are only read.
nonisolated enum ExportService {
    /// Set by `ExportBackgroundTask` while the app is in the background without GPU
    /// access, so frames are drawn on the CPU.
    static let rendersOnCPU = Mutex(false)
    enum ExportError: LocalizedError {
        case nothingToExport
        case unreadable(DayKey)
        case writerFailed(String)

        var errorDescription: String? {
            switch self {
            case .nothingToExport: "There are no clips in this range."
            case .unreadable(let day): "The clip for \(day.string) couldn't be read."
            case .writerFailed(let reason): "The video couldn't be written. \(reason)"
            }
        }
    }

    private static let log = Logger(subsystem: "everyframe", category: "export")

    struct Output: Sendable {
        let url: URL
        /// Things the user should know, such as a background that couldn't be read.
        let notes: [String]
    }

    /// Renders and joins `items` (already in day order). `progress` gets 0...1 on the main actor.
    static func export(
        _ items: [ExportItem],
        settings: ExportSettings,
        sound: SoundPlan = SoundPlan(),
        progress: @escaping @MainActor @Sendable (Double) -> Void
    ) async throws -> Output {
        guard !items.isEmpty else { throw ExportError.nothingToExport }
        // Keeps Settings from clearing, and launch from trimming, files in use.
        ExportCache.exportStarted()
        defer { ExportCache.exportEnded() }

        // Every cut is placed from the start and only then rounded to a frame, so
        // segments can differ by a frame but the rhythm never drifts.
        let timeline = ClipTimeline(clipsStart: sound.clipsStart, clipLength: settings.clipLength, clipCount: items.count)
        let frameCounts = timeline.frameCounts
        let composed = sound.composed ?? {
            let end = timeline.frame(afterClips: sound.endPadding)
            return ExportComposer.Result(leadFrames: timeline.leadFrames, tailFrames: end - timeline.totalFrames, totalFrames: end)
        }()
        var segments: [URL] = []
        var notes: [String] = []
        var clipSounds: [SoundMix.Clip] = composed.bookendSounds
        let volumes = SoundLevel.exportVolumes(clips: items.map { ($0.hasAudio, $0.sound) }, clipSound: sound.clipSound)
        // Black first (before Days, or before a shortened Opening), then the Opening.
        if composed.leadFrames > 0 {
            segments.append(try await blackSegment(frames: composed.leadFrames, settings: settings))
        }
        if let opening = composed.opening {
            segments.append(try await bookendSegment(opening, settings: settings, notes: &notes))
        }
        // The next clips are fetched (from iCloud or Photos) while this one renders, so
        // rendering rarely waits on the network or disk.
        var prefetches: [Int: Task<Void, Never>] = [:]
        // Only clips still to render: a cached one doesn't need its original.
        func prefetch(_ index: Int) {
            guard items.indices.contains(index), prefetches[index] == nil else { return }
            let item = items[index]
            let frames = frameCounts[index]
            let needsSound = volumes[index] != nil && item.soundURL != nil
            prefetches[index] = Task {
                let pictureCached = (try? segmentURL(for: item, frames: frames, settings: settings)).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
                let soundCached = !needsSound || ((try? audioURLs(for: item, frames: frames)).map {
                    FileManager.default.fileExists(atPath: $0.sound.path) || FileManager.default.fileExists(atPath: $0.silent.path)
                } ?? false)
                guard !pictureCached || !soundCached else { return }
                await MediaStore.download(item.files)
            }
        }
        defer { prefetches.values.forEach { $0.cancel() } }
        prefetch(0)
        for (index, item) in items.enumerated() {
            try Task.checkCancellation()
            let frames = frameCounts[index]
            prefetch(index + 1)
            prefetch(index + 2)
            // Its own files first, so the picture and the sound never fetch them twice at once.
            await prefetches.removeValue(forKey: index)?.value
            // The picture and the sound read the same clip separately, so they run together.
            async let picture = segment(for: item, frames: frames, settings: settings)
            async let audio = volumes[index] == nil ? nil : audioSegment(for: item, frames: frames)
            segments.append(try await picture)
            // A silent clip needs no sound file; its stretch of the mix is just quiet.
            if let volume = volumes[index], let audio = try await audio {
                clipSounds.append(SoundMix.Clip(url: audio, startFrame: timeline.cutFrame(index), volume: Float(volume)))
            }
            // Rendering dominates; mixing and joining get the last few percent.
            await progress(Double(index + 1) / Double(items.count) * 0.92)
        }

        if let ending = composed.ending {
            segments.append(try await bookendSegment(ending, settings: settings, notes: &notes))
        }
        if composed.tailFrames > 0 {
            segments.append(try await blackSegment(frames: composed.tailFrames, settings: settings))
        }
        let duration = CMTime(value: CMTimeValue(composed.totalFrames), timescale: CMTimeScale(ExportSettings.framesPerSecond))
        var mixed: URL?
        if !clipSounds.isEmpty || sound.music != nil {
            do {
                mixed = try await SoundMix.render(clips: clipSounds, music: sound.music, duration: duration, to: try exportsFolder().appendingPathComponent("Sound.m4a"))
            } catch {
                log.error("Mixing the sound failed: \(String(describing: error))")
                throw ExportError.writerFailed("The sound couldn't be mixed. \((error as NSError).localizedFailureReason ?? (error as NSError).debugDescription)")
            }
        }
        await progress(0.97)

        let output = try exportsFolder().appendingPathComponent("EveryFrame \(items.first!.day.string) to \(items.last!.day.string).mov")
        try? FileManager.default.removeItem(at: output)
        do {
            try await join(segments, sound: mixed, duration: duration, to: output)
        } catch {
            log.error("Joining failed: \(String(describing: error))")
            throw ExportError.writerFailed("The clips couldn't be joined. \((error as NSError).debugDescription)")
        }
        if let mixed { try? FileManager.default.removeItem(at: mixed) }
        await progress(1)
        return Output(url: output, notes: notes)
    }

    // MARK: - Opening and Ending

    /// An Opening or Ending: its background in the export's shape and framing, its text on
    /// top, faded from or to black. Cached under its own key, apart from Days. If a chosen
    /// photo or clip can't be read, the freeze frame is used and the user is told.
    private static func bookendSegment(_ plan: BookendPlan, settings: ExportSettings, notes: inout [String]) async throws -> URL {
        do {
            return try await renderBookend(plan, background: plan.background, settings: settings)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            guard case .media = plan.background else { throw error }
            log.error("\(plan.side.rawValue) media failed: \(error.localizedDescription)")
            notes.append(plan.side == .opening
                ? String(localized: "The Opening's photo or clip couldn't be read, so it uses the freeze frame.")
                : String(localized: "The Ending's photo or clip couldn't be read, so it uses the freeze frame."))
            return try await renderBookend(plan, background: plan.fallback, settings: settings)
        }
    }

    private static func renderBookend(_ plan: BookendPlan, background: BookendPlan.Background, settings: ExportSettings) async throws -> URL {
        let key = plan.cacheKey(settings: settings, background: background)
        let hash = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        // Named apart from rendered days, so Settings can say how much each takes.
        let url = try segmentsFolder().appendingPathComponent(ExportCache.bookendPrefix + hash).appendingPathExtension("mov")
        if ExportCache.use(url) { return url }

        let size = settings.ratio.renderSize
        let target = CGRect(x: 0, y: 0, width: size.width, height: size.height)
        let black = CIImage(color: .black).cropped(to: target)
        let overlay = await titleImage(plan.text, font: plan.font, settings: settings)
        func finished(_ frame: CIImage, index: Int) -> CIImage {
            let titled = overlay.map { $0.composited(over: frame) } ?? frame
            return faded(titled, alpha: alpha(plan, index: index))
        }

        let partial = url.deletingPathExtension().appendingPathExtension("partial.mov")
        try? FileManager.default.removeItem(at: partial)
        do {
            let writer = try SegmentWriter(url: partial, ratio: settings.ratio)
            switch background {
            case .black:
                for index in 0..<plan.frames {
                    try await writer.append(try writer.render(finished(black, index: index)), frame: index)
                }
            case .freezeFrame(let item, let clipFrames, let last):
                let still = await FreezeFrame.image(of: item, clipFrames: clipFrames, last: last)?
                    .oriented(Compositor.orientation(forQuarterTurns: item.quarterTurns))
                let base = still.map { Compositor.compose($0, ratio: settings.ratio, framing: settings.framing) } ?? black
                for index in 0..<plan.frames {
                    try await writer.append(try writer.render(finished(base, index: index)), frame: index)
                }
            case .media(let item):
                let turn = Compositor.orientation(forQuarterTurns: item.quarterTurns)
                let movie: URL? = switch item.kind {
                case .video: item.mediaURL
                case .livePhoto: item.pairedVideoURL
                case .photo: nil
                }
                if let movie {
                    await MediaStore.download([movie])
                    // From its start, holding the last frame if it's short; trimmed at the end.
                    var frames = try MovieFrames(url: movie)
                    try await frames.start()
                    for index in 0..<plan.frames {
                        try Task.checkCancellation()
                        guard let image = frames.image(at: Double(index) / Double(ExportSettings.framesPerSecond)) else {
                            throw ExportError.writerFailed("Unreadable clip.")
                        }
                        let base = Compositor.compose(image.oriented(turn), ratio: settings.ratio, framing: settings.framing)
                        try await writer.append(try writer.render(finished(base, index: index)), frame: index)
                    }
                } else {
                    await MediaStore.download([item.mediaURL])
                    guard let image = CIImage(contentsOf: item.mediaURL, options: [.applyOrientationProperty: true]) else {
                        throw ExportError.writerFailed("Unreadable photo.")
                    }
                    let base = Compositor.compose(image.oriented(turn), ratio: settings.ratio, framing: settings.framing)
                    for index in 0..<plan.frames {
                        try await writer.append(try writer.render(finished(base, index: index)), frame: index)
                    }
                }
            }
            try await writer.finish(frameCount: plan.frames)
        } catch {
            try? FileManager.default.removeItem(at: partial)
            throw error
        }
        try FileManager.default.moveItem(at: partial, to: url)
        return url
    }

    /// How much of the picture shows at a frame: rising from black over the Opening's fade,
    /// falling to black over the Ending's.
    static func alpha(_ plan: BookendPlan, index: Int) -> Double {
        guard plan.fadeFrames > 0 else { return 1 }
        let fade = Double(plan.fadeFrames)
        switch plan.side {
        case .opening: return min(1, Double(index) / fade)
        case .ending: return min(1, Double(plan.frames - 1 - index) / fade)
        }
    }

    private static func faded(_ image: CIImage, alpha: Double) -> CIImage {
        guard alpha < 1 else { return image }
        let a = CGFloat(max(0, alpha))
        return image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: a, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: a, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: a, w: 0),
        ])
    }

    /// The Opening's or Ending's text as a transparent image the size of a segment, drawn
    /// by the same view as the preview.
    private static func titleImage(_ text: String?, font: TextFont, settings: ExportSettings) async -> CIImage? {
        guard let text else { return nil }
        let size = settings.ratio.renderSize
        let image = await MainActor.run { () -> CGImage? in
            let renderer = ImageRenderer(
                content: BookendTitleView(text: text, font: font)
                    .frame(width: CGFloat(size.width), height: CGFloat(size.height))
            )
            renderer.scale = 1
            renderer.isOpaque = false
            return renderer.cgImage
        }
        return image.map { CIImage(cgImage: $0) }
    }

    /// The clip's sound for its segment, full volume, from the same middle stretch as its
    /// picture. Nil when it has none. Cached apart from the picture, so a new shape or
    /// framing doesn't redo it, and volumes are only applied in the final mix.
    /// Where a clip's sound is cached, and the marker left when it has none.
    private static func audioURLs(for item: ExportItem, frames: Int) throws -> (sound: URL, silent: URL) {
        let key = ExportSettings.audioCacheKey(mediaPath: item.mediaPath, kind: item.kind, frameCount: frames, chosenStart: item.momentStart)
        let hash = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        let url = try segmentsFolder().appendingPathComponent(hash).appendingPathExtension("caf")
        return (url, url.appendingPathExtension("silent"))
    }

    static func audioSegment(for item: ExportItem, frames: Int) async throws -> URL? {
        guard let source = item.soundURL else { return nil }
        let (url, silentMarker) = try audioURLs(for: item, frames: frames)
        if ExportCache.use(url) { return url }
        if ExportCache.use(silentMarker) { return nil }

        await MediaStore.download([source])
        let partial = url.deletingPathExtension().appendingPathExtension("partial.caf")
        try? FileManager.default.removeItem(at: partial)
        do {
            guard try await ClipAudio.render(source, frames: frames, chosenStart: item.momentStart, to: partial) else {
                FileManager.default.createFile(atPath: silentMarker.path, contents: nil)
                return nil
            }
        } catch {
            try? FileManager.default.removeItem(at: partial)
            // A clip whose sound can't be read is exported silent rather than failing.
            log.error("Sound for \(item.day.string) failed: \(error.localizedDescription)")
            return nil
        }
        try FileManager.default.moveItem(at: partial, to: url)
        return url
    }

    /// Black frames before the clips start, or after they end, when the user moves them.
    private static func blackSegment(frames: Int, settings: ExportSettings) async throws -> URL {
        let key = "black|\(frames)|\(settings.ratio.rawValue)|\(ExportSettings.framesPerSecond)"
        let hash = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        let url = try segmentsFolder().appendingPathComponent(hash).appendingPathExtension("mov")
        if ExportCache.use(url) { return url }
        let partial = url.deletingPathExtension().appendingPathExtension("partial.mov")
        try? FileManager.default.removeItem(at: partial)
        let size = settings.ratio.renderSize
        let writer = try SegmentWriter(url: partial, ratio: settings.ratio)
        let frame = try writer.render(CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: size.width, height: size.height)))
        for index in 0..<frames {
            try await writer.append(frame, frame: index)
        }
        try await writer.finish(frameCount: frames)
        try FileManager.default.moveItem(at: partial, to: url)
        return url
    }

    // MARK: - Segments

    /// Where a clip's rendered segment is cached.
    private static func segmentURL(for item: ExportItem, frames: Int, settings: ExportSettings) throws -> URL {
        let key = settings.segmentCacheKey(
            mediaPath: item.mediaPath, kind: item.kind, quarterTurns: item.quarterTurns, caption: item.caption?.lines ?? [], frameCount: frames,
            chosenStart: item.momentStart
        )
        let hash = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return try segmentsFolder().appendingPathComponent(hash).appendingPathExtension("mov")
    }

    private static func segment(for item: ExportItem, frames: Int, settings: ExportSettings) async throws -> URL {
        let turn = Compositor.orientation(forQuarterTurns: item.quarterTurns)
        let url = try segmentURL(for: item, frames: frames, settings: settings)
        if ExportCache.use(url) { return url }

        await MediaStore.download([item.mediaURL, item.pairedVideoURL].compactMap { $0 })
        let overlay = await captionImage(item.caption, settings: settings)

        // Render to a temporary name so a cancelled or failed render is never mistaken for a cached one.
        let partial = url.deletingPathExtension().appendingPathExtension("partial.mov")
        try? FileManager.default.removeItem(at: partial)
        do {
            switch item.kind {
            case .photo:
                try await renderStill(item.mediaURL, turn: turn, overlay: overlay, frames: frames, settings: settings, to: partial)
            case .livePhoto:
                if let movie = item.pairedVideoURL {
                    try await renderMovie(movie, turn: turn, overlay: overlay, frames: frames, chosenStart: item.momentStart, settings: settings, to: partial)
                } else {
                    try await renderStill(item.mediaURL, turn: turn, overlay: overlay, frames: frames, settings: settings, to: partial)
                }
            case .video:
                try await renderMovie(item.mediaURL, turn: turn, overlay: overlay, frames: frames, chosenStart: item.momentStart, settings: settings, to: partial)
            }
        } catch {
            try? FileManager.default.removeItem(at: partial)
            log.error("Segment for \(item.day.string) failed: \(error.localizedDescription)")
            throw error is CancellationError ? error : ExportError.unreadable(item.day)
        }
        try FileManager.default.moveItem(at: partial, to: url)
        return url
    }

    /// `turn` is the user's rotation, applied after the file's own orientation.
    /// The date as a transparent image the size of a segment. Drawn by the same SwiftUI
    /// view as the preview, so the two match exactly.
    private static func captionImage(_ caption: Caption?, settings: ExportSettings) async -> CIImage? {
        guard let caption else { return nil }
        let size = settings.ratio.renderSize
        let position = settings.timestampPosition
        let font = settings.timestampFont
        let image = await MainActor.run { () -> CGImage? in
            let renderer = ImageRenderer(
                content: TimestampOverlay(caption: caption, position: position, font: font)
                    .frame(width: CGFloat(size.width), height: CGFloat(size.height))
            )
            renderer.scale = 1
            renderer.isOpaque = false
            return renderer.cgImage
        }
        return image.map { CIImage(cgImage: $0) }
    }

    private static func renderStill(_ url: URL, turn: CGImagePropertyOrientation, overlay: CIImage?, frames frameCount: Int, settings: ExportSettings, to output: URL) async throws {
        guard let image = CIImage(contentsOf: url, options: [.applyOrientationProperty: true])?.oriented(turn) else {
            throw ExportError.writerFailed("Unreadable photo.")
        }
        let writer = try SegmentWriter(url: output, ratio: settings.ratio)
        let frame = try writer.render(Compositor.compose(image, ratio: settings.ratio, framing: settings.framing, overlay: overlay))
        for index in 0..<frameCount {
            try await writer.append(frame, frame: index)
        }
        try await writer.finish(frameCount: frameCount)
    }

    /// Uses the middle of the clip. A clip shorter than the chosen length holds its last
    /// frame to the end, so every segment is the same length and the rhythm stays even.
    private static func renderMovie(_ url: URL, turn: CGImagePropertyOrientation, overlay: CIImage?, frames frameCount: Int, chosenStart: Double?, settings: ExportSettings, to output: URL) async throws {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw ExportError.writerFailed("No video track.")
        }
        let duration = try await asset.load(.duration).seconds
        let transform = try await track.load(.preferredTransform)
        // The segment's own length, which can differ from the clip length by part of a frame.
        let window = ExportTiming.window(clipLength: Double(frameCount) / Double(ExportSettings.framesPerSecond), sourceDuration: duration, chosenStart: chosenStart)

        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(
            start: CMTime(seconds: window.start, preferredTimescale: 600),
            duration: CMTime(seconds: window.duration, preferredTimescale: 600)
        )
        let readerOutput = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            // Asks for SDR Rec. 709 frames, so HDR clips are converted rather than washed out.
            AVVideoColorPropertiesKey: Compositor.rec709,
        ])
        readerOutput.alwaysCopiesSampleData = false
        reader.add(readerOutput)
        guard reader.startReading() else {
            throw ExportError.writerFailed(reader.error?.localizedDescription ?? "Couldn't read the clip.")
        }
        defer { reader.cancelReading() }

        let orientation = Compositor.orientation(for: transform)
        let writer = try SegmentWriter(url: output, ratio: settings.ratio)
        var current: CMSampleBuffer?
        var pending = readerOutput.copyNextSampleBuffer()

        // Resample to 30fps: each output frame shows the latest source frame at or before
        // its time, so 60fps clips drop frames and 24fps clips repeat them. Past the end of
        // a short clip the reader has nothing more, so its last frame is repeated.
        for index in 0..<frameCount {
            try Task.checkCancellation()
            let time = window.start + Double(index) / Double(ExportSettings.framesPerSecond)
            while let next = pending, next.presentationTimeStamp.seconds <= time + 0.0001 {
                current = next
                pending = readerOutput.copyNextSampleBuffer()
            }
            guard let buffer = (current ?? pending)?.imageBuffer else { continue }
            let image = CIImage(cvPixelBuffer: buffer).oriented(orientation).oriented(turn)
            let frame = try writer.render(Compositor.compose(image, ratio: settings.ratio, framing: settings.framing, overlay: overlay))
            try await writer.append(frame, frame: index)
        }
        try await writer.finish(frameCount: frameCount)
    }

    // MARK: - Joining

    /// `sound` is the finished mix, already the video's length, laid alongside.
    private static func join(_ segments: [URL], sound: URL?, duration: CMTime, to output: URL) async throws {
        let composition = AVMutableComposition()
        guard let track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw ExportError.writerFailed("Couldn't build the video.")
        }
        var cursor = CMTime.zero
        for url in segments {
            let asset = AVURLAsset(url: url)
            guard let source = try await asset.loadTracks(withMediaType: .video).first else { continue }
            let range = try await source.load(.timeRange)
            try track.insertTimeRange(range, of: source, at: cursor)
            cursor = cursor + range.duration
        }
        // Kept alive until inserted, as a released asset's track can't be.
        let soundAsset = sound.map { AVURLAsset(url: $0) }
        if let soundAsset,
           let source = try await soundAsset.loadTracks(withMediaType: .audio).first,
           let audioTrack = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            let available = try await source.load(.timeRange).duration
            try audioTrack.insertTimeRange(CMTimeRange(start: .zero, duration: CMTimeMinimum(available, duration)), of: source, at: .zero)
        }

        // Every segment has the same size, codec and frame rate, so they can be joined
        // without re-encoding.
        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else {
            throw ExportError.writerFailed("Couldn't start the export.")
        }
        try await session.export(to: output, as: .mov)
    }

    // MARK: - Folders

    static func mixFolder() throws -> URL { try cacheFolder("Mixes") }

    static func segmentsFolder() throws -> URL { try cacheFolder("Segments") }
    static func exportsFolder() throws -> URL { try cacheFolder("Exports") }

    private static func cacheFolder(_ name: String) throws -> URL {
        let folder = try FileManager.default
            .url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
}

/// Places one frame into the export shape.
nonisolated enum Compositor {
    static let rec709: [String: String] = [
        AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
    ]

    /// A clockwise quarter-turn count as the image orientation that applies it.
    static func orientation(forQuarterTurns quarterTurns: Int) -> CGImagePropertyOrientation {
        switch ((quarterTurns % 4) + 4) % 4 {
        case 1: .right
        case 2: .down
        case 3: .left
        default: .up
        }
    }

    /// The rotation a track's preferred transform describes, as an image orientation.
    static func orientation(for transform: CGAffineTransform) -> CGImagePropertyOrientation {
        let degrees = atan2(transform.b, transform.a) * 180 / .pi
        switch Int((degrees / 90).rounded()) {
        case 1: return .right
        case 2, -2: return .down
        case -1, 3: return .left
        default: return .up
        }
    }

    /// Fit: the whole frame over a blurred, filled copy. Fill: scaled to cover, centre-cropped.
    /// With an `overlay` (the date), it's laid over the finished frame.
    static func compose(_ source: CIImage, ratio: ExportRatio, framing: Framing, overlay: CIImage?) -> CIImage {
        let frame = compose(source, ratio: ratio, framing: framing)
        return overlay.map { $0.composited(over: frame) } ?? frame
    }

    static func compose(_ source: CIImage, ratio: ExportRatio, framing: Framing) -> CIImage {
        let size = ratio.renderSize
        let target = CGRect(x: 0, y: 0, width: size.width, height: size.height)
        let image = source.transformed(by: CGAffineTransform(translationX: -source.extent.minX, y: -source.extent.minY))
        guard image.extent.width > 0, image.extent.height > 0 else { return CIImage(color: .black).cropped(to: target) }

        let source = (Double(image.extent.width), Double(image.extent.height))
        let box = (Double(target.width), Double(target.height))
        let filled = placed(image, in: target, scale: CGFloat(Framing.fill.scale(source: source, target: box)))
        switch framing {
        case .fill:
            return filled.cropped(to: target)
        case .fit:
            let background = filled
                .clampedToExtent()
                .applyingGaussianBlur(sigma: 40)
                .applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: -0.6])
                .cropped(to: target)
            let foreground = placed(image, in: target, scale: CGFloat(Framing.fit.scale(source: source, target: box)))
            return foreground.composited(over: background).cropped(to: target)
        }
    }

    private static func placed(_ image: CIImage, in target: CGRect, scale: CGFloat) -> CIImage {
        let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let dx = (target.width - scaled.extent.width) / 2 - scaled.extent.minX
        let dy = (target.height - scaled.extent.height) / 2 - scaled.extent.minY
        return scaled.transformed(by: CGAffineTransform(translationX: dx, y: dy))
    }
}

/// Writes one segment: H.264, 30fps, SDR Rec. 709, at the ratio's size.
private nonisolated final class SegmentWriter {
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let size: (width: Int, height: Int)
    private static let context = CIContext(options: [.outputColorSpace: CGColorSpace(name: CGColorSpace.itur_709)!])
    /// iOS doesn't let an app use the GPU in the background without a special grant, so
    /// an export carrying on there renders on the CPU instead: slower, but it keeps going.
    private static let cpuContext = CIContext(options: [
        .outputColorSpace: CGColorSpace(name: CGColorSpace.itur_709)!,
        .useSoftwareRenderer: true,
    ])


    init(url: URL, ratio: ExportRatio) throws {
        size = ratio.renderSize
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: size.width,
            AVVideoHeightKey: size.height,
            AVVideoColorPropertiesKey: Compositor.rec709,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 12_000_000,
                AVVideoExpectedSourceFrameRateKey: ExportSettings.framesPerSecond,
            ],
        ])
        input.expectsMediaDataInRealTime = false
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: size.width,
            kCVPixelBufferHeightKey as String: size.height,
        ])
        writer.add(input)
        guard writer.startWriting() else {
            throw ExportService.ExportError.writerFailed(writer.error?.localizedDescription ?? "")
        }
        writer.startSession(atSourceTime: .zero)
    }

    func render(_ image: CIImage) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        if let pool = adaptor.pixelBufferPool {
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
        }
        guard let buffer else { throw ExportService.ExportError.writerFailed("No frame buffer.") }
        let context = ExportService.rendersOnCPU.withLock { $0 } ? Self.cpuContext : Self.context
        context.render(image, to: buffer, bounds: CGRect(x: 0, y: 0, width: size.width, height: size.height), colorSpace: CGColorSpace(name: CGColorSpace.itur_709))
        return buffer
    }

    func append(_ buffer: CVPixelBuffer, frame: Int) async throws {
        while !input.isReadyForMoreMediaData {
            try await Task.sleep(for: .milliseconds(2))
        }
        let time = CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(ExportSettings.framesPerSecond))
        guard adaptor.append(buffer, withPresentationTime: time) else {
            throw ExportService.ExportError.writerFailed(writer.error?.localizedDescription ?? "")
        }
    }

    /// Ends the segment after its last frame, so that frame keeps its full 1/30 s.
    func finish(frameCount: Int) async throws {
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(frameCount), timescale: CMTimeScale(ExportSettings.framesPerSecond)))
        await writer.finishWriting()
        if writer.status != .completed {
            throw ExportService.ExportError.writerFailed(writer.error?.localizedDescription ?? "")
        }
    }
}

/// Reads a movie's frames in order from its start, oriented by the track's transform, for
/// an Opening or Ending's custom clip. Past the end it keeps returning the last frame.
private nonisolated struct MovieFrames {
    private let asset: AVURLAsset
    private var output: AVAssetReaderTrackOutput?
    private var reader: AVAssetReader?
    private var orientation: CGImagePropertyOrientation = .up
    private var current: CMSampleBuffer?
    private var pending: CMSampleBuffer?

    init(url: URL) throws {
        asset = AVURLAsset(url: url)
    }

    mutating func start() async throws {
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw ExportService.ExportError.writerFailed("No video track.")
        }
        orientation = Compositor.orientation(for: try await track.load(.preferredTransform))
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            AVVideoColorPropertiesKey: Compositor.rec709,
        ])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else {
            throw ExportService.ExportError.writerFailed(reader.error?.localizedDescription ?? "Couldn't read the clip.")
        }
        self.reader = reader
        self.output = output
        pending = output.copyNextSampleBuffer()
    }

    /// The latest frame at or before `time` seconds from the start.
    mutating func image(at time: Double) -> CIImage? {
        while let next = pending, next.presentationTimeStamp.seconds <= time + 0.0001 {
            current = next
            pending = output?.copyNextSampleBuffer()
        }
        guard let buffer = (current ?? pending)?.imageBuffer else { return nil }
        return CIImage(cvPixelBuffer: buffer).oriented(orientation)
    }
}
