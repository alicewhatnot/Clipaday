import ClipCore
import SwiftUI

/// One day at a time. Swiping left shows the next day and right the previous one, the
/// same gesture that changes month on the calendar. No swiping past today.
struct DayPager: View {
    @Environment(\.dismiss) private var dismiss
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
            .transition(.push(from: isMovingForward ? .trailing : .leading))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.rect)
            // Simultaneous so the clip's own touch and hold, and buttons, still work.
            .simultaneousGesture(
                DragGesture(minimumDistance: 30).onEnded { value in
                    let dx = value.translation.width
                    guard abs(dx) > 60, abs(dx) > abs(value.translation.height) * 1.5 else { return }
                    show(byAdding: dx < 0 ? 1 : -1)
                }
            )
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
