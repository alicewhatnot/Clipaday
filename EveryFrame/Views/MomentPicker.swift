import SwiftUI
import MainFrame

/// The whole clip as a line, |-----|, from 0:00 to its end, with a small playhead like the
/// Advanced timeline's. Dragging it picks where the clip starts in exports, anywhere in the
/// clip. Only the playhead moves: the clip length is an export setting, so it isn't shown
/// here, and an export starts earlier when too little is left after the playhead.
struct MomentPicker: View {
    let duration: Double
    @Binding var start: Double
    /// Called while dragging, so the clip above can show that moment.
    var onScrub: (Double) -> Void = { _ in }
    var onScrubEnded: () -> Void = {}

    @Environment(\.appTheme) private var theme
    @State private var isDragging = false

    /// Room each side so the playhead's handle isn't cut off at 0:00 or the end.
    private static let inset: CGFloat = 8
    private static let height: CGFloat = 40

    var body: some View {
        VStack(spacing: 2) {
            GeometryReader { proxy in
                let width = proxy.size.width - 2 * Self.inset
                Canvas { context, size in
                    draw(in: &context, size: size, width: width)
                }
                .contentShape(.rect)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            isDragging = true
                            let fraction = Double((value.location.x - Self.inset) / max(width, 1))
                            start = min(max(0, fraction * duration), duration)
                            onScrub(start)
                        }
                        .onEnded { _ in
                            isDragging = false
                            onScrubEnded()
                        }
                )
            }
            .frame(height: Self.height)

            HStack {
                Text(RulerScale.label(0, step: 1))
                Spacer()
                Text(RulerScale.label(duration, step: 0.1))
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
        }
        // A tick for every tenth of a second, like a slider's steps.
        .sensoryFeedback(.selection, trigger: Int((start * 10).rounded()))
        .accessibilityElement()
        .accessibilityLabel("Clip Start")
        .accessibilityValue(RulerScale.label(start, step: 0.1))
        .accessibilityAdjustableAction { direction in
            start = min(max(0, start + (direction == .increment ? 0.1 : -0.1)), duration)
            onScrub(start)
            onScrubEnded()
        }
    }

    private func draw(in context: inout GraphicsContext, size: CGSize, width: CGFloat) {
        func x(_ time: Double) -> CGFloat {
            Self.inset + CGFloat(duration > 0 ? time / duration : 0) * width
        }
        let midY = size.height * 0.62
        // The clip, end to end.
        context.fill(Path(roundedRect: CGRect(x: x(0), y: midY - 2, width: width, height: 4), cornerRadius: 2), with: .color(theme.accentColor))
        for edge in [x(0), x(duration)] {
            context.fill(Path(CGRect(x: edge - 1, y: midY - 8, width: 2, height: 16)), with: .color(.secondary))
        }
        // The playhead, its handle a small version of the timeline's.
        let playX = x(min(max(0, start), duration))
        context.fill(Path(CGRect(x: playX - 1, y: 0, width: 2, height: size.height)), with: .color(.primary))
        let half: CGFloat = isDragging ? 7 : 6
        var handle = Path()
        handle.move(to: CGPoint(x: playX - half, y: 0))
        handle.addLine(to: CGPoint(x: playX + half, y: 0))
        handle.addLine(to: CGPoint(x: playX + half, y: half * 1.3))
        handle.addLine(to: CGPoint(x: playX, y: half * 2.3))
        handle.addLine(to: CGPoint(x: playX - half, y: half * 1.3))
        handle.closeSubpath()
        context.fill(handle, with: .color(.primary))
    }
}
