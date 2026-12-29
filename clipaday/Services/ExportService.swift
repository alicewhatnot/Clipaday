import AVFoundation
import ClipCore
import CoreImage
import CryptoKit
import os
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

    /// Frames of black after the last clip.
    var tailFrames: Int { Int((max(0, endPadding) * Double(ExportSettings.framesPerSecond)).rounded()) }
}

/// A song placed against the video.
nonisolated struct MusicPlacement: Sendable {
    let url: URL
    /// Where the song's beginning sits in the video, in seconds. Negative when its
    /// start is cut off; positive when it starts later.
    var offset: Double
    /// The song's level in the mix.
    var volume: Float = 1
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
        let url: URL? = switch item.kind {
        case .photo: nil
        case .livePhoto: item.pairedVideoURL
        case .video: item.mediaURL
        }
        guard let url, MediaStore.isOnDevice(url) else { return nil }
        return try? await AVURLAsset(url: url).load(.duration).seconds
    }
}

/// Turns a range of entries into one video.
///
/// Each entry is first rendered to a standard segment (the ratio's size, 30fps, SDR) and
/// cached under a key that covers the clip and every setting that affects it, so
/// re-exporting after a small change only renders what changed. The segments are then
/// joined. Originals are only read.
nonisolated enum ExportService {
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

    private static let log = Logger(subsystem: "clipaday", category: "export")

    /// Renders and joins `items` (already in day order). `progress` gets 0...1 on the main actor.
    static func export(
        _ items: [ExportItem],
        settings: ExportSettings,
        sound: SoundPlan = SoundPlan(),
        progress: @escaping @MainActor @Sendable (Double) -> Void
    ) async throws -> URL {
        guard !items.isEmpty else { throw ExportError.nothingToExport }

        // Every cut is placed from the start and only then rounded to a frame, so
        // segments can differ by a frame but the rhythm never drifts.
        let timeline = ClipTimeline(clipsStart: sound.clipsStart, clipLength: settings.clipLength, clipCount: items.count)
        let frameCounts = timeline.frameCounts
        var segments: [URL] = []
        var clipSounds: [SoundMix.Clip] = []
        let volumes = SoundLevel.exportVolumes(clips: items.map { ($0.hasAudio, $0.sound) }, clipSound: sound.clipSound)
        if timeline.leadFrames > 0 {
            segments.append(try await blackSegment(frames: timeline.leadFrames, settings: settings))
        }
        for (index, item) in items.enumerated() {
            try Task.checkCancellation()
            let frames = frameCounts[index]
            segments.append(try await segment(for: item, frames: frames, settings: settings))
            // A silent clip needs no sound file; its stretch of the mix is just quiet.
            if let volume = volumes[index], let audio = try await audioSegment(for: item, frames: frames) {
                clipSounds.append(SoundMix.Clip(url: audio, startFrame: timeline.cutFrame(index), volume: Float(volume)))
            }
            // Rendering dominates; mixing and joining get the last few percent.
            await progress(Double(index + 1) / Double(items.count) * 0.92)
        }

        if sound.tailFrames > 0 {
            segments.append(try await blackSegment(frames: sound.tailFrames, settings: settings))
        }
        let duration = CMTime(value: CMTimeValue(timeline.totalFrames + sound.tailFrames), timescale: CMTimeScale(ExportSettings.framesPerSecond))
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

        let output = try exportsFolder().appendingPathComponent("Clip a Day \(items.first!.day.string) to \(items.last!.day.string).mov")
        try? FileManager.default.removeItem(at: output)
        do {
            try await join(segments, sound: mixed, duration: duration, to: output)
        } catch {
            log.error("Joining failed: \(String(describing: error))")
            throw ExportError.writerFailed("The clips couldn't be joined. \((error as NSError).debugDescription)")
        }
        if let mixed { try? FileManager.default.removeItem(at: mixed) }
        await progress(1)
        return output
    }

    /// The clip's sound for its segment, full volume, from the same middle stretch as its
    /// picture. Nil when it has none. Cached apart from the picture, so a new shape or
    /// framing doesn't redo it, and volumes are only applied in the final mix.
    static func audioSegment(for item: ExportItem, frames: Int) async throws -> URL? {
        guard let source = item.soundURL else { return nil }
        let key = ExportSettings.audioCacheKey(mediaPath: item.mediaPath, kind: item.kind, frameCount: frames)
        let hash = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        let url = try segmentsFolder().appendingPathComponent(hash).appendingPathExtension("caf")
        let silentMarker = url.appendingPathExtension("silent")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        if FileManager.default.fileExists(atPath: silentMarker.path) { return nil }

        await MediaStore.download([source])
        let partial = url.deletingPathExtension().appendingPathExtension("partial.caf")
        try? FileManager.default.removeItem(at: partial)
        do {
            guard try await ClipAudio.render(source, frames: frames, to: partial) else {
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
        if FileManager.default.fileExists(atPath: url.path) { return url }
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

    private static func segment(for item: ExportItem, frames: Int, settings: ExportSettings) async throws -> URL {
        let key = settings.segmentCacheKey(
            mediaPath: item.mediaPath, kind: item.kind, quarterTurns: item.quarterTurns, caption: item.caption?.lines ?? [], frameCount: frames
        )
        let turn = Compositor.orientation(forQuarterTurns: item.quarterTurns)
        let hash = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        let url = try segmentsFolder().appendingPathComponent(hash).appendingPathExtension("mov")
        if FileManager.default.fileExists(atPath: url.path) { return url }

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
                    try await renderMovie(movie, turn: turn, overlay: overlay, frames: frames, settings: settings, to: partial)
                } else {
                    try await renderStill(item.mediaURL, turn: turn, overlay: overlay, frames: frames, settings: settings, to: partial)
                }
            case .video:
                try await renderMovie(item.mediaURL, turn: turn, overlay: overlay, frames: frames, settings: settings, to: partial)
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
        let image = await MainActor.run { () -> CGImage? in
            let renderer = ImageRenderer(
                content: TimestampOverlay(caption: caption, position: position)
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
    private static func renderMovie(_ url: URL, turn: CGImagePropertyOrientation, overlay: CIImage?, frames frameCount: Int, settings: ExportSettings, to output: URL) async throws {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw ExportError.writerFailed("No video track.")
        }
        let duration = try await asset.load(.duration).seconds
        let transform = try await track.load(.preferredTransform)
        // The segment's own length, which can differ from the clip length by part of a frame.
        let window = ExportTiming.window(clipLength: Double(frameCount) / Double(ExportSettings.framesPerSecond), sourceDuration: duration)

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
    private static func exportsFolder() throws -> URL { try cacheFolder("Exports") }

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

        let filled = placed(image, in: target, scale: max(target.width / image.extent.width, target.height / image.extent.height))
        switch framing {
        case .fill:
            return filled.cropped(to: target)
        case .fit:
            let background = filled
                .clampedToExtent()
                .applyingGaussianBlur(sigma: 40)
                .applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: -0.6])
                .cropped(to: target)
            let foreground = placed(image, in: target, scale: min(target.width / image.extent.width, target.height / image.extent.height))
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
        Self.context.render(image, to: buffer, bounds: CGRect(x: 0, y: 0, width: size.width, height: size.height), colorSpace: CGColorSpace(name: CGColorSpace.itur_709))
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
