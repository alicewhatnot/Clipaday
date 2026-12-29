import AVFoundation

/// How the app's sound fits with other audio.
nonisolated enum AudioSessionService {
    /// For clips that play by themselves, like a day's clip: mixes with music already
    /// playing and follows the silent switch, as autoplaying video should.
    static func useForAutoplay() {
        set(.ambient, options: [])
    }

    /// For playback the user started, like the music timeline: plays even with the
    /// silent switch on, as a media player does.
    static func useForPlayback() {
        set(.playback, options: [])
    }

    private static func set(_ category: AVAudioSession.Category, options: AVAudioSession.CategoryOptions) {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(category, mode: .default, options: options)
        try? session.setActive(true)
    }
}
