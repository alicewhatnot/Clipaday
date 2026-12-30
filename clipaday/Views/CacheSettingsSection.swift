import SwiftUI

/// Settings > Storage: how much space the rebuildable caches take, with a button to clear
/// them. Nothing here is the user's own media, so clearing only makes the next export or
/// first look at a clip slower.
struct CacheSettingsSection: View {
    @State private var sizes: [ExportCache.Kind: Int64]?
    /// What the user asked to clear, waiting on the alert: one kind, or all of them.
    @State private var pendingClear: Set<ExportCache.Kind>?
    @State private var isClearing = false
    @State private var message: String?

    var body: some View {
        Section {
            ForEach(ExportCache.Kind.allCases, id: \.self) { row($0) }
            Button("Clear All", role: .destructive) { pendingClear = Set(ExportCache.Kind.allCases) }
                .disabled(isClearing || total == 0)
        } header: {
            Text("Storage")
        } footer: {
            Text(message ?? String(localized: "Saved so exports and clips from Photos open quickly. Everything here is made again when needed, so clearing it only slows the next export. Anything unused for 30 days is cleared on its own, and iOS can clear it when space is low."))
        }
        .task { await measure() }
        .alert(
            alertTitle,
            isPresented: Binding(get: { pendingClear != nil }, set: { if !$0 { pendingClear = nil } })
        ) {
            Button("Clear", role: .destructive) {
                if let kinds = pendingClear { Task { await clear(kinds) } }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your clips aren't touched. It's made again the next time it's needed, which takes longer.")
        }
    }

    private var alertTitle: String {
        guard let kinds = pendingClear else { return "" }
        let bytes = formatted(kinds.reduce(0) { $0 + (sizes?[$1] ?? 0) })
        if kinds.count == 1, let kind = kinds.first {
            return String(localized: "Clear \(Self.title(kind)), \(bytes)?")
        }
        return String(localized: "Clear All Cached Files, \(bytes)?")
    }

    private static func title(_ kind: ExportCache.Kind) -> String {
        switch kind {
        case .clips: String(localized: "Rendered Clips")
        case .sounds: String(localized: "Clip Sounds and Waveforms")
        case .bookends: String(localized: "Openings and Endings")
        case .videos: String(localized: "Exported Videos")
        case .photos: String(localized: "Clips from Photos")
        }
    }

    private var total: Int64 { sizes?.values.reduce(0, +) ?? 0 }

    /// The size, with a bin that clears just this kind.
    private func row(_ kind: ExportCache.Kind) -> some View {
        LabeledContent {
            HStack(spacing: 12) {
                if let sizes {
                    Text(formatted(sizes[kind] ?? 0))
                } else {
                    ProgressView()
                }
                Button("Clear \(Self.title(kind))", systemImage: "trash") { pendingClear = [kind] }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .disabled(isClearing || (sizes?[kind] ?? 0) == 0)
            }
        } label: {
            Text(Self.title(kind))
        }
    }

    private func formatted(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .file))
    }

    private func measure() async {
        sizes = await ExportCache.sizes()
    }

    private func clear(_ kinds: Set<ExportCache.Kind>) async {
        isClearing = true
        let didClear = await ExportCache.clear(kinds)
        message = didClear ? nil : String(localized: "An export is running, so the cache can't be cleared yet.")
        await measure()
        isClearing = false
    }
}
