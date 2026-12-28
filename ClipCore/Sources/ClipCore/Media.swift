/// What an entry holds. A Live Photo has two files: a still and its paired video.
public enum MediaKind: String, CaseIterable, Codable, Sendable {
    case photo
    case video
    case livePhoto
}

/// Where an entry came from. `inApp` media isn't in the camera roll until exported,
/// which is what "export everything not from the camera roll" relies on.
public enum Origin: String, CaseIterable, Codable, Sendable {
    case inApp
    case imported
}
