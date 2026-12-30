import Testing
@testable import MainFrame

struct OrientationTests {
    @Test func derivesShapeFromDisplaySize() {
        #expect(DisplaySize(width: 4032, height: 3024).orientation == .horizontal)
        #expect(DisplaySize(width: 3024, height: 4032).orientation == .vertical)
        #expect(DisplaySize(width: 3024, height: 3024).orientation == .square)
    }

    @Test(arguments: [1, 2, 3, 4])
    func exifOrientationsThatKeepPixelAxes(exif: Int) {
        let size = DisplaySize(pixelWidth: 4032, pixelHeight: 3024, exifOrientation: exif)
        #expect(size == DisplaySize(width: 4032, height: 3024))
    }

    @Test(arguments: [5, 6, 7, 8])
    func exifOrientationsThatSwapPixelAxes(exif: Int) {
        // A portrait iPhone photo is usually stored as 4032×3024 with orientation 6.
        let size = DisplaySize(pixelWidth: 4032, pixelHeight: 3024, exifOrientation: exif)
        #expect(size == DisplaySize(width: 3024, height: 4032))
        #expect(size.orientation == .vertical)
    }

    @Test func missingOrInvalidExifLeavesPixelsAsTheyAre() {
        #expect(DisplaySize(pixelWidth: 100, pixelHeight: 50, exifOrientation: nil) == DisplaySize(width: 100, height: 50))
        #expect(DisplaySize(pixelWidth: 100, pixelHeight: 50, exifOrientation: 0) == DisplaySize(width: 100, height: 50))
        #expect(DisplaySize(pixelWidth: 100, pixelHeight: 50, exifOrientation: 9) == DisplaySize(width: 100, height: 50))
    }

    @Test(arguments: [
        (0.0, 1920, 1080),
        (90.0, 1080, 1920),
        (180.0, 1920, 1080),
        (270.0, 1080, 1920),
        (-90.0, 1080, 1920),
        (450.0, 1080, 1920),
        (89.9999, 1080, 1920),
    ])
    func videoRotation(degrees: Double, width: Int, height: Int) {
        let size = DisplaySize(naturalWidth: 1920, naturalHeight: 1080, rotationDegrees: degrees)
        #expect(size == DisplaySize(width: width, height: height))
    }

    @Test func videoSizeIgnoresSignAndFractions() {
        // Some transforms report negative or fractional natural sizes.
        let size = DisplaySize(naturalWidth: -1919.6, naturalHeight: 1080.2, rotationDegrees: 0)
        #expect(size == DisplaySize(width: 1920, height: 1080))
    }

    @Test func nonFiniteRotationIsTreatedAsNone() {
        let size = DisplaySize(naturalWidth: 1920, naturalHeight: 1080, rotationDegrees: .nan)
        #expect(size == DisplaySize(width: 1920, height: 1080))
    }

    @Test(arguments: [
        (0.0, Orientation.horizontal),
        (90.0, .vertical),
        (180.0, .horizontal),
        (270.0, .vertical),
        (-90.0, .vertical),
        (360.0, .horizontal),
    ])
    func holdingOrientationFromCaptureAngle(angle: Double, expected: Orientation) {
        #expect(Orientation(captureRotationAngle: angle) == expected)
    }

    @Test func squareMatchesEitherPreference() {
        #expect(Orientation.square.matches(.horizontal))
        #expect(Orientation.square.matches(.vertical))
        #expect(Orientation.horizontal.matches(.horizontal))
        #expect(!Orientation.horizontal.matches(.vertical))
        #expect(!Orientation.vertical.matches(.horizontal))
    }

    @Test func rotateHintOnlyShowsOnAMismatch() {
        #expect(RotateHint.shouldShow(holding: .vertical, preference: .horizontal))
        #expect(RotateHint.shouldShow(holding: .horizontal, preference: .vertical))
        #expect(!RotateHint.shouldShow(holding: .horizontal, preference: .horizontal))
        #expect(!RotateHint.shouldShow(holding: .vertical, preference: .vertical))
        #expect(!RotateHint.shouldShow(holding: nil, preference: .horizontal))
        #expect(!RotateHint.shouldShow(holding: .vertical, preference: nil))
    }

    @Test func preferenceRawValuesAreStable() {
        // These are persisted in user defaults; renaming a case would lose the choice.
        #expect(FilmingPreference(rawValue: "horizontal") == .horizontal)
        #expect(FilmingPreference(rawValue: "vertical") == .vertical)
    }
}

@Suite struct UserRotationTests {
    @Test func oddTurnsSwapTheSize() {
        let landscape = DisplaySize(width: 1920, height: 1080)
        #expect(landscape.rotated(byQuarterTurns: 1) == DisplaySize(width: 1080, height: 1920))
        #expect(landscape.rotated(byQuarterTurns: 1).orientation == .vertical)
        #expect(landscape.rotated(byQuarterTurns: 3) == DisplaySize(width: 1080, height: 1920))
        #expect(landscape.rotated(byQuarterTurns: -1) == DisplaySize(width: 1080, height: 1920))
    }

    @Test func evenTurnsKeepTheSize() {
        let landscape = DisplaySize(width: 1920, height: 1080)
        #expect(landscape.rotated(byQuarterTurns: 0) == landscape)
        #expect(landscape.rotated(byQuarterTurns: 2) == landscape)
    }
}
