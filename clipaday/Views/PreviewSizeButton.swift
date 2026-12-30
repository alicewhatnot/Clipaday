import SwiftUI

/// Makes a preview larger or smaller. Small previews show it beside them, so it's clear
/// they can grow; large ones show it in their corner, and a tap anywhere on them shrinks
/// them too.
struct PreviewSizeButton: View {
    @Binding var isLarge: Bool

    var body: some View {
        Button(isLarge ? "Make Preview Smaller" : "Make Preview Larger",
               systemImage: isLarge ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") {
            withAnimation(.snappy) { isLarge.toggle() }
        }
        .labelStyle(.iconOnly)
        .font(.footnote.weight(.semibold))
        .foregroundStyle(isLarge ? AnyShapeStyle(.white) : AnyShapeStyle(.tint))
        .frame(width: 32, height: 32)
        .background(isLarge ? AnyShapeStyle(.black.opacity(0.45)) : AnyShapeStyle(.tint.opacity(0.15)), in: .circle)
        .contentShape(.circle)
        .buttonStyle(.plain)
    }
}

extension View {
    /// The large preview's shrink button in its corner, and a tap anywhere on it shrinks it.
    func shrinksOnTap(_ isLarge: Binding<Bool>) -> some View {
        overlay(alignment: .topTrailing) {
            PreviewSizeButton(isLarge: isLarge).padding(8)
        }
        .contentShape(.rect)
        .onTapGesture { withAnimation(.snappy) { isLarge.wrappedValue = false } }
        .accessibilityAction(named: "Make Preview Smaller") { isLarge.wrappedValue = false }
    }
}
