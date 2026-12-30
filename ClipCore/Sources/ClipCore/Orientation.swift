import Foundation

/// How the user usually films. Only a default for hints and, later, export shape:
/// it never restricts capture and never changes existing entries.
public enum FilmingPreference: String, CaseIterable, Codable, Sendable {
    case horizontal
    case vertical
}

/// The shape of a piece of media, or how the phone is being held.
public enum Orientation: String, Sendable {
    case horizontal
    case vertical
    case square

    public init(width: Int, height: Int) {
        if width > height {
            self = .horizontal
        } else if height > width {
            self = .vertical
        } else {
            self = .square
        }
    }

    /// How the phone is held, from the back camera's horizon-level capture angle
    /// (`AVCaptureDevice.RotationCoordinator`). The sensor is landscape, so 90° and 270°
    /// mean the phone is upright.
    public init(captureRotationAngle degrees: Double) {
        switch Rotation.normalizedQuarterTurn(degrees) {
        case 90, 270: self = .vertical
        default: self = .horizontal
        }
    }

    /// Square media suits either preference.
    public func matches(_ preference: FilmingPreference) -> Bool {
        switch (self, preference) {
        case (.square, _), (.horizontal, .horizontal), (.vertical, .vertical): true
        default: false
        }
    }
}

/// Width and height as the media is shown, after rotation metadata is applied.
/// Stored on every entry; orientation is always derived from it.
public struct DisplaySize: Hashable, Codable, Sendable {
    public var width: Int
    public var height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    /// For stills. EXIF orientations 5–8 are rotated a quarter turn, so the stored
    /// pixels are sideways compared with how the photo is shown.
    public init(pixelWidth: Int, pixelHeight: Int, exifOrientation: Int?) {
        if let exifOrientation, (5...8).contains(exifOrientation) {
            self.init(width: pixelHeight, height: pixelWidth)
        } else {
            self.init(width: pixelWidth, height: pixelHeight)
        }
    }

    /// For video. `rotationDegrees` comes from the track's preferred transform.
    public init(naturalWidth: Double, naturalHeight: Double, rotationDegrees: Double) {
        let width = Int(abs(naturalWidth).rounded())
        let height = Int(abs(naturalHeight).rounded())
        switch Rotation.normalizedQuarterTurn(rotationDegrees) {
        case 90, 270: self.init(width: height, height: width)
        default: self.init(width: width, height: height)
        }
    }

    public var orientation: Orientation { Orientation(width: width, height: height) }

    /// The size after the user turns the clip by `quarterTurns` quarter turns. Odd turns
    /// swap width and height; negative turns count anticlockwise.
    public func rotated(byQuarterTurns quarterTurns: Int) -> DisplaySize {
        quarterTurns.isMultiple(of: 2) ? self : DisplaySize(width: height, height: width)
    }
}

/// Whether the camera should show its small rotate hint. It's only a nudge: capture
/// is never blocked. No hint until both the preference and the phone's position are known.
public enum RotateHint {
    public static func shouldShow(holding: Orientation?, preference: FilmingPreference?) -> Bool {
        guard let holding, let preference else { return false }
        return !holding.matches(preference)
    }
}

enum Rotation {
    /// Snaps any angle, including negative ones, to 0, 90, 180 or 270.
    static func normalizedQuarterTurn(_ degrees: Double) -> Int {
        guard degrees.isFinite else { return 0 }
        let quarterTurns = Int((degrees / 90).rounded())
        return ((quarterTurns % 4) + 4) % 4 * 90
    }
}
