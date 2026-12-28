import SwiftUI

/// The app's colours, beyond the accent. Each is a colour set in Assets.xcassets with a
/// light and a dark value, so tweak them there rather than here.
///
/// The accent (`AccentColor`, plum) is the global tint, so buttons, toggles and pickers
/// pick it up without being named; use `.tint` or `Color.accentColor` for it.
enum Theme {
    /// Page background: sand in light mode, black in dark.
    static let canvas = Color("Canvas")
    /// An empty day's square on the calendar.
    static let dayFill = Color("DayFill")
    /// A second, quieter highlight (sage), for things next to the accent such as the
    /// year's progress bar.
    static let secondaryHighlight = Color("SecondaryHighlight")
}

extension View {
    /// The canvas behind a form, in place of the system's grey.
    func canvasFormBackground() -> some View {
        scrollContentBackground(.hidden).background(Theme.canvas)
    }
}
