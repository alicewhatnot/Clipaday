import MainFrame
import SwiftUI

/// One day at a time. Swiping left shows the next day and right the previous one, the
/// same gesture that changes month on the calendar. No swiping past today.
struct DayPager: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var day: DayKey
    /// Which way the page slides when the day changes.
    @State private var isMovingForward = true
    private let onDayChange: (DayKey) -> Void

    init(day: DayKey, onDayChange: @escaping (DayKey) -> Void) {
        _day = State(initialValue: day)
        self.onDayChange = onDayChange
    }

    var body: some View {
        DayView(day: day)
            // A fresh view per day, so one day's playback and dialogs never carry over.
            .id(day)
            // With Reduce Motion on, the next day fades in rather than sliding.
            .transition(reduceMotion ? .opacity : .push(from: isMovingForward ? .trailing : .leading))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Only the clip (or an empty day's placeholder) takes the swipe, through
            // `daySwipeArea()`: on the whole page, dragging the volume slider changed day.
            .environment(\.daySwipe, DaySwipe { show(byAdding: $0) })
            .clipped()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
    }

    private func show(byAdding offset: Int) {
        let next = day.adding(days: offset)
        guard next <= DayKey.today else { return }
        isMovingForward = offset > 0
        withAnimation(.snappy) { day = next }
        onDayChange(next)
    }
}

/// Changes the day by an offset: +1 for the next day, -1 for the previous one.
struct DaySwipe {
    let change: (Int) -> Void
}

extension EnvironmentValues {
    @Entry var daySwipe: DaySwipe?
}

extension View {
    /// Where a horizontal swipe changes the day: the clip, or an empty day's placeholder.
    /// Simultaneous, so the clip's own touch and hold still work.
    func daySwipeArea() -> some View {
        modifier(DaySwipeArea())
    }
}

private struct DaySwipeArea: ViewModifier {
    @Environment(\.daySwipe) private var daySwipe

    func body(content: Content) -> some View {
        content
            .contentShape(.rect)
            .simultaneousGesture(
                DragGesture(minimumDistance: 30).onEnded { value in
                    let dx = value.translation.width
                    guard abs(dx) > 60, abs(dx) > abs(value.translation.height) * 1.5 else { return }
                    daySwipe?.change(dx < 0 ? 1 : -1)
                }
            )
            // The swipe for VoiceOver: actions, and its three-finger scroll.
            .accessibilityAction(named: "Next Day") { daySwipe?.change(1) }
            .accessibilityAction(named: "Previous Day") { daySwipe?.change(-1) }
            .accessibilityScrollAction { edge in
                switch edge {
                case .trailing: daySwipe?.change(1)
                case .leading: daySwipe?.change(-1)
                default: break
                }
            }
    }
}
