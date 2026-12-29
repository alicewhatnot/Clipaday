import Foundation

/// The two screens that can sit around the daily clips: the Opening before Days, and the
/// Ending after them.
public enum BookendSide: String, Hashable, Codable, Sendable, CaseIterable {
    case opening
    case ending
}
