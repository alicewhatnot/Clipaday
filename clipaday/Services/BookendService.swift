import AVFoundation
import ClipCore
import CoreImage
import os
import PhotosUI
import SwiftUI

/// Photos and clips chosen from the library for an Opening or Ending, copied into the app
/// so they can be read at export time. Like songs they're per export: copies from earlier
/// exports are cleared when a new one starts. The library's originals are never touched.
nonisolated enum BookendLibrary {
    static func folder() throws -> URL {
        let folder = try FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("Bookends", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Clears copies no export uses any more, keeping the files named in `keeping`. The
    /// user's own files are never touched.
    static func removeAll(keeping: Set<String>) {
        guard let folder = try? folder(),
              let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return }
        for file in files where !keeping.contains(file.lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    static func removeAll() {
        guard let folder = try? folder(),
              let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return }
        for file in files { try? FileManager.default.removeItem(at: file) }
    }

    /// The file for a chosen photo or clip, wherever it came from.
    static func url(for media: BookendMedia) throws -> URL {
        switch media.source {
        case .day: try MediaStore.url(for: media.mediaPath)
        case .library: try folder().appendingPathComponent(media.mediaPath)
        }
    }

    static func pairedURL(for media: BookendMedia) -> URL? {
        guard let path = media.pairedVideoPath else { return nil }
        return try? MediaStore.url(for: path)
    }

    /// The media as the exporter's item, so it gets exactly the same shape, framing and
    /// rotation handling as a day's clip.
    static func item(for media: BookendMedia, day: DayKey) -> ExportItem? {
        guard let url = try? url(for: media) else { return nil }
        return ExportItem(
            day: day, kind: media.kind, mediaPath: media.mediaPath, mediaURL: url,
            pairedVideoURL: pairedURL(for: media), quarterTurns: media.quarterTurns,
            sound: media.sound, hasAudio: media.hasAudio
        )
    }

    /// A photo or video picked in the system picker, copied in. Nil if it couldn't be read.
    static func importPicked(_ item: PhotosPickerItem) async -> BookendMedia? {
        let folder = try? folder()
        guard let folder else { return nil }
        let isVideo = item.supportedContentTypes.contains { $0.conforms(to: .movie) }
        if isVideo, let movie = try? await item.loadTransferable(type: PickedMovie.self) {
            let name = UUID().uuidString + "." + (movie.url.pathExtension.isEmpty ? "mov" : movie.url.pathExtension)
            let destination = folder.appendingPathComponent(name)
            guard (try? FileManager.default.moveItem(at: movie.url, to: destination)) != nil else { return nil }
            let hasAudio = await MediaInspector.hasAudio(at: destination) ?? false
            return BookendMedia(source: .library, mediaPath: name, kind: .video, hasAudio: hasAudio)
        }
        guard let data = try? await item.loadTransferable(type: Data.self) else { return nil }
        let type = item.supportedContentTypes.first { $0.conforms(to: .image) }
        let name = UUID().uuidString + "." + (type?.preferredFilenameExtension ?? "heic")
        guard (try? data.write(to: folder.appendingPathComponent(name))) != nil else { return nil }
        return BookendMedia(source: .library, mediaPath: name, kind: .photo)
    }

    /// Whether the chosen media can still be read: a day may have been replaced or deleted.
    static func isReadable(_ media: BookendMedia) async -> Bool {
        guard let item = item(for: media, day: .today) else { return false }
        let url = item.kind == .livePhoto ? (item.pairedVideoURL ?? item.mediaURL) : item.mediaURL
        await MediaStore.download([url])
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        if item.kind == .photo { return CGImageSourceCreateWithURL(url as CFURL, nil) != nil }
        return ((try? await AVURLAsset(url: url).loadTracks(withMediaType: .video))?.isEmpty == false)
    }
}

/// A movie from the photo picker, received as a file.
private struct PickedMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            // The received file only lasts for this call, so it's copied somewhere ours.
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + received.file.pathExtension)
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PickedMovie(url: copy)
        }
    }
}

/// The frame an Opening or Ending freezes on: the first visible frame of the first clip,
/// or the last of the last, exactly as the clip's segment shows it (its middle stretch,
/// holding the last frame when it's short). Oriented as the file is, before the user's
/// rotation, which is applied with the shape and framing.
nonisolated enum FreezeFrame {
    static func image(of item: ExportItem, clipFrames: Int, last: Bool, maxPixelSize: CGFloat? = nil) async -> CIImage? {
        let movie: URL? = switch item.kind {
        case .video: item.mediaURL
        case .livePhoto: item.pairedVideoURL
        case .photo: nil
        }
        guard let movie else {
            await MediaStore.download([item.mediaURL])
            return CIImage(contentsOf: item.mediaURL, options: [.applyOrientationProperty: true]).map { scaled($0, to: maxPixelSize) }
        }
        await MediaStore.download([movie])
        let asset = AVURLAsset(url: movie)
        guard let duration = try? await asset.load(.duration).seconds else { return nil }
        let fps = Double(ExportSettings.framesPerSecond)
        let window = ExportTiming.window(clipLength: Double(clipFrames) / fps, sourceDuration: duration, chosenStart: item.momentStart)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        if let maxPixelSize { generator.maximumSize = CGSize(width: maxPixelSize, height: maxPixelSize) }
        let time: Double
        if last {
            // The segment's last frame shows the latest source frame at or before it.
            time = min(window.start + Double(max(0, clipFrames - 1)) / fps, max(0, duration - 0.001))
            generator.requestedTimeToleranceBefore = CMTime(seconds: 1 / fps, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = .zero
        } else {
            time = window.start
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = CMTime(seconds: 1 / fps, preferredTimescale: 600)
        }
        guard let image = try? await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image else { return nil }
        return CIImage(cgImage: image)
    }

    /// A chosen photo, or the first frame of a chosen clip, which plays from its start.
    static func start(of item: ExportItem, maxPixelSize: CGFloat? = nil) async -> CIImage? {
        let movie: URL? = switch item.kind {
        case .video: item.mediaURL
        case .livePhoto: item.pairedVideoURL
        case .photo: nil
        }
        guard let movie else {
            await MediaStore.download([item.mediaURL])
            return CIImage(contentsOf: item.mediaURL, options: [.applyOrientationProperty: true]).map { scaled($0, to: maxPixelSize) }
        }
        await MediaStore.download([movie])
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: movie))
        generator.appliesPreferredTrackTransform = true
        if let maxPixelSize { generator.maximumSize = CGSize(width: maxPixelSize, height: maxPixelSize) }
        guard let image = try? await generator.image(at: .zero).image else { return nil }
        return CIImage(cgImage: image)
    }

    private static func scaled(_ image: CIImage, to maxPixelSize: CGFloat?) -> CIImage {
        guard let maxPixelSize else { return image }
        let scale = min(1, maxPixelSize / max(image.extent.width, image.extent.height))
        return scale < 1 ? image.transformed(by: CGAffineTransform(scaleX: scale, y: scale)) : image
    }
}

/// The Opening's or Ending's text: white, centred, wrapping and shrinking to stay inside
/// safe margins in any shape, with a soft shadow and a light dimming behind for any
/// background. Drawn by the preview and, through `ImageRenderer`, the export, so they match.
struct BookendTitleView: View {
    let text: String
    var font: TextFont = .system

    var body: some View {
        GeometryReader { geometry in
            let unit = min(geometry.size.width, geometry.size.height)
            ZStack {
                Color.black.opacity(0.25)
                Text(text)
                    .font(font.font(size: unit * 0.11))
                    .multilineTextAlignment(.center)
                    .lineLimit(6)
                    .minimumScaleFactor(0.25)
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.5), radius: unit * 0.015, y: unit * 0.004)
                    .padding(.horizontal, geometry.size.width * 0.1)
                    .padding(.vertical, geometry.size.height * 0.1)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .allowsHitTesting(false)
    }
}

/// An Opening or Ending as the exporter renders it.
nonisolated struct BookendPlan: Sendable {
    enum Background: Sendable {
        case freezeFrame(ExportItem, clipFrames: Int, last: Bool)
        case black
        case media(ExportItem)
    }

    let side: BookendSide
    /// Its first frame in the video.
    let startFrame: Int
    let frames: Int
    let background: Background
    let text: String?
    var font: TextFont = .system
    let fadeFrames: Int
    /// What to use if the chosen media can't be read.
    let fallback: Background

    /// Covers everything that changes the picture, and nothing about Days, so changing an
    /// Opening or Ending never re-renders a day's clip.
    func cacheKey(settings: ExportSettings, background: Background) -> String {
        let backgroundPart: String = switch background {
        case .black: "black"
        case .freezeFrame(let item, let clipFrames, let last): "freeze|\(item.mediaPath)|\(item.kind.rawValue)|\(item.quarterTurns)|\(clipFrames)|\(last)" + ExportTiming.momentKey(item.momentStart)
        case .media(let item): "media|\(item.mediaPath)|\(item.kind.rawValue)|\(item.quarterTurns)"
        }
        // Named only when it isn't the system's, so segments cached before fonts stay valid.
        let fontPart = text == nil || font == .system ? "" : "|\(font.rawValue)"
        return "b1|\(side.rawValue)|\(frames)f|\(fadeFrames)|\(settings.ratio.rawValue)|\(settings.framing.rawValue)|\(backgroundPart)|\(text ?? "")\(fontPart)"
    }
}

/// Turns the timeline settings into what the export (and the timeline's sound) need: where
/// each Opening and Ending sits, and the song's fades. One place, so the preview and the
/// export agree.
nonisolated enum ExportComposer {
    struct Result: Sendable {
        var opening: BookendPlan?
        var ending: BookendPlan?
        /// Black frames at the start: before Days with no Opening, or before a shortened one.
        var leadFrames: Int
        /// Black frames after Days (and the Ending) to the End line.
        var tailFrames: Int
        var totalFrames: Int
        /// The song's fade in from 0:00, in seconds.
        var musicFadeIn: Double = 0
        /// The song's fade out, ending at the End line.
        var musicFadeOut: Double = 0
        /// Sound from custom Opening or Ending clips.
        var bookendSounds: [SoundMix.Clip] = []
    }

    static func compose(music: MusicSettings, clipLength: Double, items: [ExportItem], day: DayKey) -> Result {
        let fps = Double(ExportSettings.framesPerSecond)
        let timeline = ClipTimeline(clipsStart: music.clipsStart, clipLength: clipLength, clipCount: items.count)
        let layout = TrackLayout(music: music, clipLength: clipLength, clipCount: items.count)
        let counts = timeline.frameCounts
        let bpm = music.effectiveBPM
        let endingEndFrame = layout.endingRange == nil ? timeline.totalFrames : timeline.frame(afterClips: layout.endingShownLength)
        let endFrame = max(endingEndFrame, timeline.frame(afterClips: music.endPadding))
        var result = Result(leadFrames: timeline.leadFrames, tailFrames: endFrame - endingEndFrame, totalFrames: endFrame)

        func plan(_ side: BookendSide, settings: Bookend, startFrame: Int, frames: Int, segment: Double) -> BookendPlan? {
            guard frames > 0, let first = items.first, let lastItem = items.last else { return nil }
            let freeze: BookendPlan.Background = side == .opening
                ? .freezeFrame(first, clipFrames: counts.first ?? frames, last: false)
                : .freezeFrame(lastItem, clipFrames: counts.last ?? frames, last: true)
            let background: BookendPlan.Background = switch settings.background {
            case .freezeFrame: freeze
            case .black: .black
            case .custom: settings.media.flatMap { BookendLibrary.item(for: $0, day: day) }.map { .media($0) } ?? freeze
            }
            let fade = settings.fade.duration(bpm: bpm, segment: segment)
            return BookendPlan(
                side: side, startFrame: startFrame, frames: frames, background: background,
                text: settings.shownText, font: settings.font, fadeFrames: min(frames, Int((fade * fps).rounded())), fallback: freeze
            )
        }

        if let range = layout.openingRange {
            // A shortened Opening starts later, black before it.
            let start = min(timeline.leadFrames, max(0, Int((range.lowerBound * fps).rounded())))
            let length = range.upperBound - range.lowerBound
            result.opening = plan(.opening, settings: music.opening, startFrame: start, frames: timeline.leadFrames - start, segment: length)
            if result.opening != nil { result.leadFrames = start }
            if music.song != nil, music.opening.fadesMusic {
                result.musicFadeIn = music.opening.fade.duration(bpm: bpm, segment: length)
            }
        }
        if layout.endingRange != nil {
            result.ending = plan(.ending, settings: music.ending, startFrame: timeline.totalFrames, frames: endingEndFrame - timeline.totalFrames, segment: layout.endingShownLength)
            if music.song != nil, music.ending.fadesMusic {
                result.musicFadeOut = music.ending.fade.duration(bpm: bpm, segment: layout.endingShownLength)
            }
        }
        for (plan, settings) in [(result.opening, music.opening), (result.ending, music.ending)] {
            guard let plan, case .media(let item) = plan.background, let media = settings.customMedia, media.hasAudio,
                  let url = item.soundURL else { continue }
            let volume = SoundLevel.mixed(clip: media.sound, clipSound: music.clipSound)
            guard volume > 0 else { continue }
            let length = Double(plan.frames) / fps
            let fade = Double(plan.fadeFrames) / fps
            var clip = SoundMix.Clip(url: url, startFrame: plan.startFrame, volume: Float(volume), sourceRange: (0, length))
            if plan.side == .opening { clip.fadeIn = fade } else { clip.fadeOut = fade }
            clip.length = length
            result.bookendSounds.append(clip)
        }
        return result
    }
}
