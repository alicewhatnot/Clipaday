import ClipCore
import SwiftUI

/// The clip length rows: a label and a slider. The export and music screens both show
/// one, on the same stored length, so moving either moves both. With a tempo it steps in
/// whole beats (or half beats) and shows both units; without, it steps in tenths of a second.
struct ClipLengthControl: View {
    @Binding var clipLength: Double
    let bpm: Double?
    var halfBeats = false

    var body: some View {
        // Half beats step like whole beats of a tempo twice as fast.
        let scale = ClipLengthScale(bpm: bpm.map { halfBeats ? $0 * 2 : $0 })
        LabeledContent("Clip Length") {
            Text(Self.text(clipLength, bpm: bpm, halfBeats: halfBeats))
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
            Text(endText(scale.range.lowerBound))
        } maximumValueLabel: {
            Text(endText(scale.range.upperBound))
        }
        .accessibilityValue(Self.text(clipLength, bpm: bpm, halfBeats: halfBeats))
        .font(.footnote)
        .foregroundStyle(.secondary)
        // One tick per step: a tenth, or a beat.
        .sensoryFeedback(.selection, trigger: clipLength)
    }

    /// "1.0s", or "2 beats · 1.04s" with a tempo ("1½ beats · 0.79s" with half beats).
    static func text(_ length: Double, bpm: Double?, halfBeats: Bool = false) -> String {
        guard let bpm else { return seconds(length, digits: 1) }
        let beats = Tempo.beatCount(nearest: length, bpm: bpm, halfBeats: halfBeats)
        let time = seconds(length, digits: 2)
        if beats == beats.rounded() {
            let whole = Int(beats)
            return whole == 1 ? String(localized: "1 beat · \(time)") : String(localized: "\(whole) beats · \(time)")
        }
        return beats < 1
            ? String(localized: "\(beatsText(beats)) beat · \(time)")
            : String(localized: "\(beatsText(beats)) beats · \(time)")
    }

    /// "½", "1", "1½": a number of beats to the half.
    static func beatsText(_ beats: Double) -> String {
        let whole = Int(beats.rounded(.down))
        let half = beats - Double(whole) >= 0.25 ? "½" : ""
        return whole == 0 ? (half.isEmpty ? "0" : half) : "\(whole)\(half)"
    }

    static func seconds(_ value: Double, digits: Int) -> String {
        value.formatted(.number.precision(.fractionLength(digits))) + "s"
    }

    /// The slider's ends: seconds, or beats (the slider counts half beats with `halfBeats`).
    private func endText(_ value: Double) -> String {
        guard bpm != nil else { return Self.seconds(value, digits: 1) }
        return Self.beatsText(halfBeats ? value / 2 : value)
    }
}
