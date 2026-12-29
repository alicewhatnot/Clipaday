import ClipCore
import SwiftUI

/// The clip length rows: a label and a slider. The export and music screens both show
/// one, on the same stored length, so moving either moves both. With a tempo it steps in
/// whole beats and shows both units; without, it steps in tenths of a second.
struct ClipLengthControl: View {
    @Binding var clipLength: Double
    let bpm: Double?

    var body: some View {
        let scale = ClipLengthScale(bpm: bpm)
        LabeledContent("Clip Length") {
            Text(Self.text(clipLength, bpm: bpm))
                .monospacedDigit()
                .contentTransition(.numericText(value: clipLength))
        }
        Slider(
            value: Binding(
                get: { scale.sliderValue(for: clipLength) },
                set: { clipLength = scale.length(forSlider: $0) }
            ),
            in: scale.range,
            step: scale.step
        ) {
            Text("Clip Length")
        } minimumValueLabel: {
            Text(Self.endText(scale.range.lowerBound, bpm: bpm))
        } maximumValueLabel: {
            Text(Self.endText(scale.range.upperBound, bpm: bpm))
        }
        .accessibilityValue(Self.text(clipLength, bpm: bpm))
        .font(.footnote)
        .foregroundStyle(.secondary)
        // One tick per step: a tenth, or a beat.
        .sensoryFeedback(.selection, trigger: clipLength)
    }

    /// "1.0s", or "2 beats · 1.04s" with a tempo.
    static func text(_ length: Double, bpm: Double?) -> String {
        guard let bpm else { return seconds(length, digits: 1) }
        let beats = Tempo.beats(nearest: length, bpm: bpm)
        return String(localized: "\(beats) beats · \(seconds(length, digits: 2))")
    }

    static func seconds(_ value: Double, digits: Int) -> String {
        value.formatted(.number.precision(.fractionLength(digits))) + "s"
    }

    private static func endText(_ value: Double, bpm: Double?) -> String {
        bpm == nil ? seconds(value, digits: 1) : String(localized: "\(Int(value))")
    }
}
