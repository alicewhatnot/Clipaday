import MainFrame
import SwiftUI
import UIKit

extension TextFont {
    /// The font at `size`, bold so it reads over any picture. A fixed size: text on clips
    /// is sized from the frame, not Dynamic Type.
    func font(size: CGFloat, weight: Font.Weight = .bold) -> Font {
        switch self {
        case .system: .system(size: size, weight: weight)
        case .rounded: .system(size: size, weight: weight, design: .rounded)
        case .serif: .system(size: size, weight: weight, design: .serif)
        case .mono: .system(size: size, weight: weight, design: .monospaced)
        default: boldFaceName.map { Font.custom($0, fixedSize: size) } ?? .system(size: size, weight: weight)
        }
    }

    /// Whether this device has it. The system's own designs always are.
    var isAvailable: Bool {
        boldFaceName.map { UIFont(name: $0, size: 12) != nil } ?? true
    }

    /// The fonts this device can draw, in list order.
    static let available: [TextFont] = allCases.filter(\.isAvailable)
}

/// Which text a font list is choosing for.
enum FontTarget {
    case opening, ending, date
}

/// A list of fonts, each showing the user's own text in it; tapping one chooses it and
/// goes back. "Use for All Text" makes any choice apply to the Opening, the Ending and
/// the date together.
struct FontPickerView: View {
    let target: FontTarget
    @Binding var music: MusicSettings
    /// The text to show in each font: what this text will say.
    let sample: String

    @AppStorage(AppSettings.timestampFont) private var timestampFontRaw = TextFont.system.rawValue
    @AppStorage(AppSettings.fontForAllText) private var isForAllText = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme

    private var selection: TextFont {
        switch target {
        case .opening: music.opening.font
        case .ending: music.ending.font
        case .date: TextFont(rawValue: timestampFontRaw) ?? .system
        }
    }

    var body: some View {
        Form {
            Section {
                Toggle("Use for All Text", isOn: Binding(
                    get: { isForAllText },
                    set: { isOn in
                        isForAllText = isOn
                        if isOn { apply(selection) }
                    }
                ))
            } footer: {
                Text("Uses the same font for the Opening, the Ending and the date on clips.")
            }
            Section {
                ForEach(TextFont.available, id: \.self) { font in
                    Button {
                        apply(font)
                        dismiss()
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(sample)
                                    .font(font.font(size: 22))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.5)
                                Text(font.name)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if font == selection {
                                Image(systemName: "checkmark")
                                    .fontWeight(.semibold)
                                    .foregroundStyle(theme.accentColor)
                            }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(font.name)
                    .accessibilityAddTraits(font == selection ? .isSelected : [])
                }
            }
        }
        .canvasFormBackground()
        .navigationTitle("Font")
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.selection, trigger: selection)
        #if DEBUG
        // Testing aid: `-pickFont snellRoundhand` chooses that font here, as a tap would.
        .task {
            guard let raw = UserDefaults.standard.string(forKey: "pickFont"),
                  let font = TextFont(rawValue: raw), TextFont.available.contains(font),
                  DebugLaunch.once("pickFont") else { return }
            try? await Task.sleep(for: .seconds(1.5))
            apply(font)
            dismiss()
        }
        #endif
    }

    /// Sets this text's font, or every text's with "Use for All Text" on.
    private func apply(_ font: TextFont) {
        if isForAllText || target == .opening { music.opening.font = font }
        if isForAllText || target == .ending { music.ending.font = font }
        if isForAllText || target == .date { timestampFontRaw = font.rawValue }
    }
}

/// The row that opens the font list, showing the current font in itself.
struct FontRow: View {
    let target: FontTarget
    @Binding var music: MusicSettings
    let sample: String
    let current: TextFont
    @State private var isShowingList = false

    var body: some View {
        Button {
            isShowingList = true
        } label: {
            LabeledContent("Font") {
                HStack(spacing: 6) {
                    Text(current.name)
                        .font(current.font(size: 17, weight: .regular))
                    Image(systemName: "chevron.forward")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .navigationDestination(isPresented: $isShowingList) {
            FontPickerView(target: target, music: $music, sample: sample)
        }
        #if DEBUG
        // Testing aid: `-openFonts date|opening|ending` opens that text's font list.
        .task {
            let name: String = switch target { case .opening: "opening"; case .ending: "ending"; case .date: "date" }
            guard UserDefaults.standard.string(forKey: "openFonts") == name, DebugLaunch.once("fonts") else { return }
            try? await Task.sleep(for: .seconds(1))
            isShowingList = true
        }
        #endif
    }
}
