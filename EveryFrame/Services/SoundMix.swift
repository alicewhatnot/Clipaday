import AVFoundation
import MainFrame
import os

/// Reads one clip's sound for its segment.
nonisolated enum ClipAudio {
    static let sampleRate = 48_000
    /// About 10 ms, faded in and out at every cut so joins never click. Not a creative
    /// fade: too short to hear as one.
    static let fadeSamples = 480

    /// Writes the middle stretch of `source`'s sound, exactly `frames` video frames long,
    /// as 48 kHz stereo PCM at full volume. A clip shorter than that goes quiet for the
    /// rest, while its picture holds. Returns false, writing nothing, when it has no sound.
    static func render(_ source: URL, frames: Int, chosenStart: Double? = nil, to output: URL) async throws -> Bool {
        let asset = AVURLAsset(url: source)
        // Only the clip's own sound track: an iPhone video's spatial copy would double it.
        guard let track = try await MediaInspector.soundTrack(of: asset) else { return false }
        let tracks = [track]
        let sourceDuration = try await asset.load(.duration).seconds
        let length = Double(frames) / Double(ExportSettings.framesPerSecond)
        let window = ExportTiming.window(clipLength: length, sourceDuration: sourceDuration, chosenStart: chosenStart)

        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(
            start: CMTime(seconds: window.start, preferredTimescale: 600),
            duration: CMTime(seconds: window.duration, preferredTimescale: 600)
        )
        let mixOutput = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsBigEndianKey: false,
        ])
        reader.add(mixOutput)
        guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadUnknown) }
        defer { reader.cancelReading() }

        // Exactly the segment's length: 1,600 samples per frame at 30 fps.
        let total = frames * sampleRate / ExportSettings.framesPerSecond
        var left = [Float](repeating: 0, count: total)
        var right = [Float](repeating: 0, count: total)
        var written = 0
        while written < total, let buffer = mixOutput.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            var length = 0
            var pointer: UnsafeMutablePointer<CChar>?
            guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &pointer) == kCMBlockBufferNoErr,
                  let pointer else { continue }
            let samples = length / MemoryLayout<Float>.size / 2
            pointer.withMemoryRebound(to: Float.self, capacity: samples * 2) { floats in
                let count = min(samples, total - written)
                for index in 0..<count {
                    left[written + index] = floats[index * 2]
                    right[written + index] = floats[index * 2 + 1]
                }
                written += count
            }
        }

        // Fades in at the cut, and out at the cut or where a short clip's sound runs out.
        let fade = min(fadeSamples, written / 2)
        if fade > 0 {
            for index in 0..<fade {
                let gain = Float(index) / Float(fade)
                left[index] *= gain
                right[index] *= gain
                left[written - 1 - index] *= gain
                right[written - 1 - index] *= gain
            }
        }

        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(sampleRate), channels: 2, interleaved: false),
              let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(total)),
              let channels = pcm.floatChannelData else { throw CocoaError(.fileWriteUnknown) }
        pcm.frameLength = AVAudioFrameCount(total)
        left.withUnsafeBufferPointer { channels[0].update(from: $0.baseAddress!, count: total) }
        right.withUnsafeBufferPointer { channels[1].update(from: $0.baseAddress!, count: total) }
        let file = try AVAudioFile(forWriting: output, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        try file.write(from: pcm)
        return true
    }
}

/// Builds the video's sound from each clip's cached sound and the song. The export and
/// the music preview both use it, so what's heard while lining things up is what the
/// export contains.
nonisolated enum SoundMix {
    struct Clip: Sendable {
        let url: URL
        /// The clip's first frame in the video.
        let startFrame: Int
        /// Its own level times the export's clip sound.
        let volume: Float
        /// The stretch of `url` to use. Nil for a cached clip sound, used whole; the music
        /// preview reads straight from the original instead, to start playing sooner.
        var sourceRange: (start: Double, duration: Double)?
        /// Seconds to fade up from silence at the start, or down to it at the end, as an
        /// Opening or Ending's custom clip does with its picture. `length` is how long the
        /// clip plays, for the fade out.
        var fadeIn: Double = 0
        var fadeOut: Double = 0
        var length: Double = 0

        var hasFades: Bool { fadeIn > 0 || fadeOut > 0 }
    }

    private static let log = Logger(subsystem: "everyframe", category: "export")

    /// An audio-only composition of the clips and song, cut off at `duration`, with the
    /// clip volumes as an audio mix.
    /// Off the main thread: for a year of clips, inserting each one takes a moment, and
    /// the Timeline rebuilds this after every drag.
    @concurrent
    static func build(clips: [Clip], music: MusicPlacement?, duration: CMTime) async throws -> sending (AVMutableComposition, AVMutableAudioMix) {
        let composition = AVMutableComposition()
        var parameters: [AVMutableAudioMixInputParameters] = []
        // A track can only be inserted while its asset is alive; a released asset makes
        // the insert fail with an unhelpful -12780.
        var sources: [AVURLAsset] = []

        // Day clips share one track, each setting its level at its start. A clip that fades
        // gets a track of its own, so its ramps don't touch its neighbours.
        // Every clip's track opened at once, and kept for the next build: the Timeline
        // rebuilds this after each drag, and opening a year of files one by one each time
        // was slow.
        let opened = await SoundSources.shared.open(clips.map(\.url))
        let plain = clips.filter { !$0.hasFades }
        if !plain.isEmpty, let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            let input = AVMutableAudioMixInputParameters(track: track)
            for clip in plain {
                guard let opened = opened[clip.url] else { continue }
                sources.append(opened.asset)
                let source = opened.track
                let start = CMTime(value: CMTimeValue(clip.startFrame), timescale: CMTimeScale(ExportSettings.framesPerSecond))
                guard start < duration else { continue }
                var range = opened.timeRange
                if let part = clip.sourceRange {
                    range = CMTimeRange(
                        start: CMTime(seconds: part.start, preferredTimescale: 48_000),
                        duration: CMTimeMinimum(CMTime(seconds: part.duration, preferredTimescale: 48_000), range.end - CMTime(seconds: part.start, preferredTimescale: 48_000))
                    )
                    guard range.duration > .zero else { continue }
                }
                range.duration = CMTimeMinimum(range.duration, duration - start)
                try track.insertTimeRange(range, of: source, at: start)
                input.setVolume(clip.volume, at: start)
            }
            parameters.append(input)
        }
        for clip in clips where clip.hasFades {
            guard let opened = opened[clip.url],
                  let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
            sources.append(opened.asset)
            let source = opened.track
            let start = CMTime(value: CMTimeValue(clip.startFrame), timescale: CMTimeScale(ExportSettings.framesPerSecond))
            guard start < duration else { continue }
            var range = opened.timeRange
            if let part = clip.sourceRange {
                range.duration = CMTimeMinimum(range.duration, CMTime(seconds: part.duration, preferredTimescale: 48_000))
            }
            range.duration = CMTimeMinimum(range.duration, duration - start)
            try track.insertTimeRange(range, of: source, at: start)
            let input = AVMutableAudioMixInputParameters(track: track)
            input.setVolume(clip.volume, at: .zero)
            if clip.fadeIn > 0 {
                input.setVolumeRamp(fromStartVolume: 0, toEndVolume: clip.volume, timeRange: CMTimeRange(start: start, duration: CMTime(seconds: clip.fadeIn, preferredTimescale: 48_000)))
            }
            if clip.fadeOut > 0 {
                let end = start + CMTime(seconds: clip.length, preferredTimescale: 48_000)
                let fade = CMTime(seconds: clip.fadeOut, preferredTimescale: 48_000)
                input.setVolumeRamp(fromStartVolume: clip.volume, toEndVolume: 0, timeRange: CMTimeRange(start: end - fade, duration: fade))
            }
            parameters.append(input)
        }

        if let music, music.volume > 0 {
            parameters += try await insertMusic(music, into: composition, duration: duration, keeping: &sources)
        }

        let mix = AVMutableAudioMix()
        mix.inputParameters = parameters
        withExtendedLifetime(sources) {}
        return (composition, mix)
    }

    /// The song, once or repeated to the End line (`MusicSchedule`), with its level set by
    /// ramps that follow every fade. Repeats that overlap alternate between two tracks, so
    /// each fades on its own.
    private static func insertMusic(_ music: MusicPlacement, into composition: AVMutableComposition, duration: CMTime, keeping sources: inout [AVURLAsset]) async throws -> [AVMutableAudioMixInputParameters] {
        // A song synced from another device may still be in iCloud.
        await MediaStore.download([music.url])
        let asset = AVURLAsset(url: music.url)
        sources.append(asset)
        guard let source = try await asset.loadTracks(withMediaType: .audio).first else { return [] }
        let songLength = try await asset.load(.duration).seconds
        let schedule = MusicSchedule(
            offset: music.offset, songLength: songLength, loops: music.loops, crossfade: music.crossfade,
            duration: duration.seconds, volume: Double(music.volume),
            songFadeIn: music.songFadeIn, songFadeOut: music.songFadeOut,
            bookendFadeIn: music.fadeIn, bookendFadeOut: music.fadeOut
        )
        func time(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 48_000) }

        let trackCount = (schedule.segments.map(\.track).max() ?? 0) + 1
        var tracks: [AVMutableCompositionTrack] = []
        for _ in 0..<trackCount {
            guard let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { return [] }
            tracks.append(track)
        }
        let inputs = tracks.map { AVMutableAudioMixInputParameters(track: $0) }
        for (index, input) in inputs.enumerated() {
            let first = schedule.segments.first { $0.track == index }
            input.setVolume(first.map { Float(schedule.gain(at: $0.at, in: $0)) } ?? 0, at: .zero)
        }
        for segment in schedule.segments {
            let range = CMTimeRange(start: time(segment.sourceStart), duration: time(segment.length))
            try tracks[segment.track].insertTimeRange(range, of: source, at: time(segment.at))
            let points = schedule.breakpoints(in: segment)
            for (from, to) in zip(points, points.dropFirst()) {
                inputs[segment.track].setVolumeRamp(
                    fromStartVolume: Float(schedule.gain(at: from, in: segment)),
                    toEndVolume: Float(schedule.gain(at: to, in: segment)),
                    timeRange: CMTimeRange(start: time(from), end: time(to))
                )
            }
        }
        return inputs
    }

    /// The mix as one AAC file, encoded once, so cuts never fall on an encoder boundary.
    static func render(clips: [Clip], music: MusicPlacement?, duration: CMTime, to output: URL) async throws -> URL? {
        let (composition, mix) = try await build(clips: clips, music: music, duration: duration)
        guard !composition.tracks.isEmpty,
              let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetAppleM4A) else { return nil }
        session.audioMix = mix
        try? FileManager.default.removeItem(at: output)
        try await session.export(to: output, as: .m4a)
        log.info("Mixed \(clips.count) clip sounds\(music == nil ? "" : " and a song")")
        return output
    }
}

/// Sound files opened for mixing, kept so the next mix doesn't open them again. Each is
/// kept with its modification date, so a file rendered again at the same path (a cleared
/// cache) is opened afresh. Kept to a few years of clips, then started afresh.
actor SoundSources {
    static let shared = SoundSources()

    struct Opened: @unchecked Sendable {
        let asset: AVURLAsset
        /// The clip's own sound (`MediaInspector.soundTrack`), not a spatial copy.
        let track: AVAssetTrack
        let timeRange: CMTimeRange
    }

    private enum Loaded: @unchecked Sendable {
        case sound(Opened)
        /// Read, and has no sound track.
        case silent
        /// Couldn't be read (missing, or still downloading): not remembered, so it's tried again.
        case unreadable
    }

    private struct Entry {
        let modified: Date
        let value: Opened?
    }

    private static let limit = 2000
    private var entries: [URL: Entry] = [:]

    /// Each of `urls` with sound, opened several at a time.
    func open(_ urls: [URL]) async -> [URL: Opened] {
        if entries.count > Self.limit { entries = [:] }
        var dates: [URL: Date] = [:]
        var missing: [URL] = []
        for url in Set(urls) {
            guard let modified = Self.modified(url) else { continue }
            dates[url] = modified
            if entries[url]?.modified != modified { missing.append(url) }
        }
        if !missing.isEmpty {
            let results = await withTaskGroup(of: (URL, Loaded).self) { group in
                var results: [(URL, Loaded)] = []
                var next = missing.makeIterator()
                // A handful at once: enough to overlap the waits, without opening hundreds of files together.
                for _ in 0..<8 {
                    guard let url = next.next() else { break }
                    group.addTask { (url, await Self.load(url)) }
                }
                for await result in group {
                    results.append(result)
                    if let url = next.next() { group.addTask { (url, await Self.load(url)) } }
                }
                return results
            }
            for (url, loaded) in results {
                guard let modified = dates[url] else { continue }
                switch loaded {
                case .sound(let opened): entries[url] = Entry(modified: modified, value: opened)
                case .silent: entries[url] = Entry(modified: modified, value: nil)
                case .unreadable: entries[url] = nil
                }
            }
        }
        var found: [URL: Opened] = [:]
        for url in urls {
            if let value = entries[url]?.value, entries[url]?.modified == dates[url] { found[url] = value }
        }
        return found
    }

    private static func modified(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    private static func load(_ url: URL) async -> Loaded {
        let asset = AVURLAsset(url: url)
        guard let tracks = try? await asset.loadTracks(withMediaType: .audio) else { return .unreadable }
        guard !tracks.isEmpty else { return .silent }
        guard let track = try? await MediaInspector.soundTrack(of: asset) else { return .silent }
        guard let range = try? await track.load(.timeRange) else { return .unreadable }
        return .sound(Opened(asset: asset, track: track, timeRange: range))
    }
}
