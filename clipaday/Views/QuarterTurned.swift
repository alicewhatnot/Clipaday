import SwiftUI

/// Shows content turned clockwise by quarter turns while still filling the space it's
/// given. A sideways turn lays the content out with width and height swapped first.
/// Only the display turns: a clip's files are never rotated.
struct QuarterTurned<Content: View>: View {
    let quarterTurns: Int
    @ViewBuilder let content: Content

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let isSideways = !quarterTurns.isMultiple(of: 2)
            content
                .frame(width: isSideways ? size.height : size.width, height: isSideways ? size.width : size.height)
                .rotationEffect(.degrees(Double(quarterTurns) * 90))
                .frame(width: size.width, height: size.height)
        }
    }
}
