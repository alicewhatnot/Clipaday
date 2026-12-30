import SwiftUI

/// Its content in a vertical scroll view when `scrolls`, or as it is otherwise. Pages
/// laid out to fit one screen use it at accessibility text sizes, so they only change
/// for the people who need them to.
struct ScrollsWhen<Content: View>: View {
    let scrolls: Bool
    @ViewBuilder let content: Content

    init(_ scrolls: Bool, @ViewBuilder content: () -> Content) {
        self.scrolls = scrolls
        self.content = content()
    }

    var body: some View {
        if scrolls {
            ScrollView(.vertical) { content }
        } else {
            content
        }
    }
}
