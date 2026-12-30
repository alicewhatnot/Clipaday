import MainFrame
import SwiftUI

/// Shown once, on first launch. The answer is only a default.
struct OnboardingView: View {
    @AppStorage(AppSettings.filmingPreference) private var preferenceRaw = ""
    @State private var selection: FilmingPreference?
    /// The option icons grow and shrink with the text size; 56 points at the default.
    @ScaledMetric(relativeTo: .largeTitle) private var iconSize: CGFloat = 56
    @ScaledMetric(relativeTo: .largeTitle) private var iconHeight: CGFloat = 72

    var body: some View {
        // As laid out when it fits; at large text sizes, the same page in a scroll view.
        ViewThatFits(in: .vertical) {
            page
            ScrollView { page }
        }
    }

    private var page: some View {
        VStack(spacing: 32) {
            Spacer()

            VStack(spacing: 12) {
                Text("How do you usually film?")
                    .font(.largeTitle.bold())
                    .multilineTextAlignment(.center)
                Text("This is just a starting point. You can film either way, and change it any time in Settings.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            HStack(spacing: 16) {
                ForEach(FilmingPreference.allCases, id: \.self) { option in
                    optionButton(option)
                }
            }

            Spacer()

            Button {
                if let selection { preferenceRaw = selection.rawValue }
            } label: {
                Text("Continue").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(selection == nil)
        }
        .padding(24)
    }

    private func optionButton(_ option: FilmingPreference) -> some View {
        let isSelected = selection == option
        return Button {
            selection = option
        } label: {
            VStack(spacing: 12) {
                Image(systemName: option.systemImage)
                    .font(.system(size: iconSize, weight: .light))
                    .frame(height: iconHeight)
                Text(option.title).font(.headline)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 24)
            .background(.fill.tertiary, in: .rect(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear), lineWidth: 3)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

#Preview {
    OnboardingView()
}
