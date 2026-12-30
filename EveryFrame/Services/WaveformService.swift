import AVFoundation
import MainFrame
import CryptoKit

/// Reads a song's loudness for the timeline, off the main thread, and caches it so the
/// song is only read once.
nonisolated enum WaveformService {
    static let bucketsPerSecond = 100.0

    @concurrent
    static func waveform(for url: URL, cacheKey: String) async throws -> Waveform {
        let hash = SHA256.hash(data: Data(cacheKey.utf8)).map { String(format: "%02x", $0) }.joined()
        let cache = try folder().appendingPathComponent(hash).appendingPathExtension("json")
        if ExportCache.use(cache), let data = try? Data(contentsOf: cache), let saved = try? JSONDecoder().decode(Waveform.self, from: data) {
            return saved
        }

        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        let reader = try AVAssetReader(asset: asset)
        // Mono at a low rate: plenty for drawing and finding hits, and quick to read.
        let sampleRate = 12_000.0
        let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsBigEndianKey: false,
        ])
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadUnknown) }

        let samplesPerBucket = Int(sampleRate / bucketsPerSecond)
        var peaks: [Float] = []
        var current: Float = 0
        var count = 0
        while let buffer = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            var length = 0
            var pointer: UnsafeMutablePointer<CChar>?
            guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &pointer) == kCMBlockBufferNoErr,
                  let pointer else { continue }
            let samples = length / MemoryLayout<Float>.size
            pointer.withMemoryRebound(to: Float.self, capacity: samples) { floats in
                for index in 0..<samples {
                    current = max(current, abs(floats[index]))
                    count += 1
                    if count == samplesPerBucket {
                        peaks.append(current)
                        current = 0
                        count = 0
                    }
                }
            }
        }
        if count > 0 { peaks.append(current) }

        // Scaled so the loudest moment fills the lane, whatever the song's level.
        let loudest = peaks.max() ?? 0
        let waveform = Waveform(peaks: loudest > 0 ? peaks.map { $0 / loudest } : peaks, bucketsPerSecond: bucketsPerSecond)
        if let data = try? JSONEncoder().encode(waveform) { try? data.write(to: cache, options: .atomic) }
        return waveform
    }

    static func folder() throws -> URL {
        let folder = try FileManager.default
            .url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("Waveforms", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
}
