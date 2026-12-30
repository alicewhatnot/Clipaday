import Foundation

/// A typeface for text drawn on an export: the Opening's and Ending's text and the date on
/// clips, each chosen separately. All come with iOS, so nothing is bundled; the app hides
/// any a device lacks.
public enum TextFont: String, CaseIterable, Codable, Sendable {
    case system, rounded, serif, mono
    case avenirNext, futura, gillSans, optima
    case georgia, baskerville, didot, palatino
    case americanTypewriter, rockwell, copperplate
    case markerFelt, chalkboard, noteworthy, bradleyHand, snellRoundhand

    /// Its name in the list.
    public var name: String {
        switch self {
        case .system: "System"
        case .rounded: "Rounded"
        case .serif: "New York"
        case .mono: "Monospaced"
        case .avenirNext: "Avenir Next"
        case .futura: "Futura"
        case .gillSans: "Gill Sans"
        case .optima: "Optima"
        case .georgia: "Georgia"
        case .baskerville: "Baskerville"
        case .didot: "Didot"
        case .palatino: "Palatino"
        case .americanTypewriter: "American Typewriter"
        case .rockwell: "Rockwell"
        case .copperplate: "Copperplate"
        case .markerFelt: "Marker Felt"
        case .chalkboard: "Chalkboard"
        case .noteworthy: "Noteworthy"
        case .bradleyHand: "Bradley Hand"
        case .snellRoundhand: "Snell Roundhand"
        }
    }

    /// The PostScript name of the bold face drawn, for the fonts that aren't one of the
    /// system's own designs. Text on clips is bold so it reads over any picture.
    public var boldFaceName: String? {
        switch self {
        case .system, .rounded, .serif, .mono: nil
        case .avenirNext: "AvenirNext-Bold"
        case .futura: "Futura-Bold"
        case .gillSans: "GillSans-Bold"
        case .optima: "Optima-Bold"
        case .georgia: "Georgia-Bold"
        case .baskerville: "Baskerville-Bold"
        case .didot: "Didot-Bold"
        case .palatino: "Palatino-Bold"
        case .americanTypewriter: "AmericanTypewriter-Bold"
        case .rockwell: "Rockwell-Bold"
        case .copperplate: "Copperplate-Bold"
        case .markerFelt: "MarkerFelt-Wide"
        case .chalkboard: "ChalkboardSE-Bold"
        case .noteworthy: "Noteworthy-Bold"
        case .bradleyHand: "BradleyHandITCTT-Bold"
        case .snellRoundhand: "SnellRoundhand-Bold"
        }
    }
}
