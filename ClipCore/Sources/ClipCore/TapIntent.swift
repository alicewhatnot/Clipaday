import Foundation

/// Tells a tap from the start of a swipe, for day cells that sit under a swipe gesture
/// rather than in a scroll view (which cancels its buttons' taps by itself).
///
/// A day opens only when the finger lifts without having moved noticeably, and not while
/// the page it's on is still sliding in, so a touch that stops a moving calendar doesn't
/// open a day either.
public struct TapIntent: Sendable {
    /// Further than this, in points, and the touch is a swipe.
    public static let slop = 10.0
    /// How long after the page changes a touch only stops it.
    public static let settleTime = 0.35

    public private(set) var hasMoved = false
    private var touchStart: (x: Double, y: Double)?
    private var pageChangedAt: Date?

    public init() {}

    /// Each update of the touch: where it started and how far it's gone. A new start
    /// begins a new touch.
    public mutating func touch(startX: Double, startY: Double, dx: Double, dy: Double) {
        if touchStart.map({ $0.x != startX || $0.y != startY }) ?? true {
            touchStart = (startX, startY)
            hasMoved = false
        }
        if (dx * dx + dy * dy).squareRoot() > Self.slop { hasMoved = true }
    }

    /// The touch has lifted; the next one starts fresh.
    public mutating func touchEnded() {
        touchStart = nil
    }

    public mutating func pageChanged(at date: Date = .now) {
        pageChangedAt = date
    }

    /// Whether a button's tap, firing as the finger lifts, should act.
    public func allowsTap(at date: Date = .now) -> Bool {
        guard !hasMoved else { return false }
        guard let pageChangedAt else { return true }
        return date.timeIntervalSince(pageChangedAt) >= Self.settleTime
    }
}
