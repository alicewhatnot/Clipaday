#if DEBUG
import Observation
import SwiftUI

/// Debug-only readout of what the camera session is doing, shown on the camera screen
/// so a single screenshot from a device explains a blank preview.
@MainActor
@Observable
final class CameraDiagnostics {
    static let shared = CameraDiagnostics()
    private(set) var lines: [String] = []

    func add(_ message: String) {
        let time = Date.now.formatted(.dateTime.hour().minute().second())
        lines.append("\(time) \(message)")
        if lines.count > 14 { lines.removeFirst(lines.count - 14) }
    }
}

struct CameraDiagnosticsOverlay: View {
    private let diagnostics = CameraDiagnostics.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(diagnostics.lines.enumerated()), id: \.offset) { _, line in
                Text(line)
            }
        }
        .font(.system(size: 9, design: .monospaced))
        .foregroundStyle(.green)
        .padding(6)
        .background(.black.opacity(0.6))
        .allowsHitTesting(false)
    }
}
#endif
