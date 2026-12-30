import AVFoundation

/// How the app's sound fits with other audio.
nonisolated enum AudioSessionService {
    /// For clips that play by themselves, like a day's clip: mixes with music already
    /// playing and follows the silent switch, as autoplaying video should.
    static func useForAutoplay() {
        set(.ambient, options: [])
    }

    /// For a day's clip, which the user opened to watch: heard even with the silent switch
    /// on, but mixed with music already playing rather than stopping it.
    static func useForDayClip() {
        set(.playback, options: [.mixWithOthers])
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
