import SwiftUI

/// Settings > Storage: how much space the rebuildable caches take, with a button to clear
/// them. Nothing here is the user's own media, so clearing only makes the next export or
/// first look at a clip slower.
struct CacheSettingsSection: View {
    @State private var sizes: [ExportCache.Kind: Int64]?
    @State private var isConfirmingClear = false
    @State private var isClearing = false
    @State private var message: String?

    var body: some View {
        Section {
            row("Rendered Clips", .clips)
            row("Clip Sounds and Waveforms", .sounds)
            row("Openings and Endings", .bookends)
            row("Exported Videos", .videos)
            row("Clips from Photos", .photos)
            Button("Clear Cache", role: .destructive) { isConfirmingClear = true }
                .disabled(isClearing || total == 0)
        } header: {
            Text("Storage")
        } footer: {
            Text(message ?? String(localized: "Saved so exports and clips from Photos open quickly. Everything here is made again when needed, so clearing it only slows the next export. Anything unused for 30 days is cleared on its own, and iOS can clear it when space is low."))
        }
        .task { await measure() }
        .alert("Clear \(formatted(total))?", isPresented: $isConfirmingClear) {
            Button("Clear Cache", role: .destructive) { Task { await clear() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your clips aren't touched. The next export will take longer while it renders them again.")
        }
    }

    private var total: Int64 { sizes?.values.reduce(0, +) ?? 0 }

    private func row(_ title: LocalizedStringKey, _ kind: ExportCache.Kind) -> some View {
        LabeledContent(title) {
            if let sizes {
                Text(formatted(sizes[kind] ?? 0))
            } else {
                ProgressView()
            }
        }
    }

    private func formatted(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .file))
    }

    private func measure() async {
        sizes = await ExportCache.sizes()
    }

    private func clear() async {
        isClearing = true
        let didClear = await ExportCache.clear()
        message = didClear ? nil : String(localized: "An export is running, so the cache can't be cleared yet.")
        await measure()
        isClearing = false
    }
}
