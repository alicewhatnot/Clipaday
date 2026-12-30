import MainFrame
import SwiftUI

/// The date on an exported clip: the year, then the day in larger type.
/// Sized from the frame rather than in points, so the preview and the rendered video
/// (which draws this same view) look the same at any size.
struct TimestampOverlay: View {
    let caption: Caption
    let position: TimestampSettings.Position
    var font: TextFont = .system

    var body: some View {
        GeometryReader { geometry in
            let unit = min(geometry.size.width, geometry.size.height)
            VStack(alignment: position.isLeading ? .leading : .trailing, spacing: 0) {
                if let top = caption.top {
                    Text(top).font(font.font(size: unit * 0.05, weight: .semibold))
                }
                if let day = caption.day {
                    Text(day).font(font.font(size: unit * 0.09))
                }
            }
            .multilineTextAlignment(position.isLeading ? .leading : .trailing)
            .lineLimit(1)
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.45), radius: unit * 0.012, y: unit * 0.003)
            .padding(unit * 0.05)
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: alignment)
        }
        .allowsHitTesting(false)
    }

    private var alignment: Alignment {
        switch position {
        case .topLeft: .topLeading
        case .topRight: .topTrailing
        case .bottomLeft: .bottomLeading
        case .bottomRight: .bottomTrailing
        }
    }
}
