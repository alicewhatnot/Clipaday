import MainFrame
import SwiftUI

/// The export's shape and framing, remembered for the next export.
struct ShapeEditorView: View {
    @Binding var ratioRaw: String
    @Binding var framingRaw: String
    let preference: FilmingPreference

    private var ratio: ExportRatio { ExportRatio(rawValue: ratioRaw) ?? ExportRatio.defaultRatio(for: preference) }
    private var framing: Binding<Framing> {
        Binding { Framing(rawValue: framingRaw) ?? .fill } set: { framingRaw = $0.rawValue }
    }

    var body: some View {
        Form {
            Section("Recommended") {
                ForEach(ExportRatio.recommended(for: preference), id: \.self) { option in
                    ratioRow(option, note: nil)
                }
            }
            Section("Other Shapes") {
                ForEach(ExportRatio.others(for: preference), id: \.self) { option in
                    ratioRow(option, note: String(localized: "Crops a lot"))
                }
            }
            Section {
                Picker("Framing", selection: framing) {
                    Text("Fit").tag(Framing.fit)
                    Text("Fill").tag(Framing.fill)
                }
                .pickerStyle(.segmented)
            } header: {
                Text("Framing")
            } footer: {
                switch framing.wrappedValue {
                case .fit: Text("Shows each whole clip, with a blurred background where it doesn't fill the shape.")
                case .fill: Text("Fills the shape, cropping the edges of clips that don't match it.")
                }
            }
        }
        .canvasFormBackground()
        .sensoryFeedback(.selection, trigger: ratioRaw)
        .sensoryFeedback(.selection, trigger: framingRaw)
    }

    private func ratioRow(_ option: ExportRatio, note: String?) -> some View {
        Button {
            ratioRaw = option.rawValue
        } label: {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 3)
                    .strokeBorder(.secondary, lineWidth: 1.5)
                    .aspectRatio(CGFloat(option.widthUnits) / CGFloat(option.heightUnits), contentMode: .fit)
                    .frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.rawValue).foregroundStyle(.primary)
                    if let note {
                        Text(note).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if option == ratio {
                    Image(systemName: "checkmark").foregroundStyle(.tint).fontWeight(.semibold)
                }
            }
        }
        .accessibilityAddTraits(option == ratio ? .isSelected : [])
    }
}

/// The date drawn on each day's clip.
struct DateEditorView: View {
    /// The first day of the period, for the style examples.
    let firstDay: DayKey
    /// For the font list, which can set the Opening's and Ending's font too.
    @Binding var music: MusicSettings

    @AppStorage(AppSettings.timestampFont) private var fontRaw = TextFont.system.rawValue
    @AppStorage(AppSettings.timestampYear) private var showsYear = true
    @AppStorage(AppSettings.timestampMonth) private var showsMonth = true
    @AppStorage(AppSettings.timestampShown) private var showsTimestamp = AppSettings.defaultShowsTimestamp
    @AppStorage(AppSettings.timestampPosition) private var positionRaw = TimestampSettings.Position.bottomLeft.rawValue
    @AppStorage(AppSettings.timestampStyle) private var styleRaw = TimestampSettings.DateStyle.short.rawValue

    private var timestamp: TimestampSettings {
        TimestampSettings(
            isShown: showsTimestamp,
            showsYear: showsYear,
            showsMonth: showsMonth,
            position: TimestampSettings.Position(rawValue: positionRaw) ?? .bottomLeft,
            style: TimestampSettings.DateStyle(rawValue: styleRaw) ?? .short,
            font: TextFont(rawValue: fontRaw) ?? .system
        )
    }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $showsTimestamp) { PlusLabel("Show Date") }
                // Only what applies: the details appear once the date is on.
                if showsTimestamp {
                    Toggle("Month", isOn: $showsMonth)
                    // The year needs the month: a year over a bare day number reads oddly.
                    if showsMonth {
                        Toggle("Year", isOn: $showsYear)
                    }
                    Picker("Position", selection: $positionRaw) {
                        ForEach(TimestampSettings.Position.allCases, id: \.self) { position in
                            Text(position.title).tag(position.rawValue)
                        }
                    }
                }
            } footer: {
                if showsTimestamp, !PlusStore.shared.isUnlocked {
                    Text("\(Image(systemName: PlusMark.symbol)) The date on clips is part of Plus. Try it in the preview; exporting with it needs Plus.")
                } else if !showsTimestamp {
                    Text("No date is shown on the clips.")
                } else if timestamp.includesYear {
                    Text("The year goes on top, with the date underneath.")
                }
            }
            if showsTimestamp {
                Section("Style") {
                    Picker("Date Style", selection: $styleRaw) {
                        ForEach(TimestampSettings.DateStyle.allCases, id: \.self) { style in
                            Text(example(style)).tag(style.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                    FontRow(target: .date, music: $music, sample: example(timestamp.style), current: timestamp.font)
                }
            }
        }
        .canvasFormBackground()
        .sensoryFeedback(.selection, trigger: timestamp)
    }

    /// The date as each style would write it, for the first day in the period.
    private func example(_ style: TimestampSettings.DateStyle) -> String {
        var example = timestamp
        example.style = style
        example.isShown = true
        return example.dateLine(for: firstDay) ?? ""
    }
}

extension TimestampSettings.Position {
    var title: String {
        switch self {
        case .topLeft: String(localized: "Top Left")
        case .topRight: String(localized: "Top Right")
        case .bottomLeft: String(localized: "Bottom Left")
        case .bottomRight: String(localized: "Bottom Right")
        }
    }
}
