import MainFrame
import Photos
import SwiftUI

/// What the user picked in `DayPhotoPicker`.
enum DayPhotoChoice {
    /// A library photo or video, by its local identifier.
    case asset(String)
    /// The system picker instead, for a photo that isn't near the day.
    case browseAll
}

/// The library's photos and videos by the day they were taken, opened at the day being
/// filled, so a clip for a gap months back doesn't mean remembering when a photo was
/// taken. The system picker can't show dates or open at one, hence this. Needs read
/// access; with limited access it shows only the shared photos and says so.
struct DayPhotoPicker: View {
    let day: DayKey
    let onChoose: (DayPhotoChoice) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var access: Access = .checking
    /// Days either side of `day` that are shown.
    @State private var earlierDays = 3
    @State private var laterDays = 3
    @State private var groups: [DayGroup] = []
    @State private var imageManager = PHCachingImageManager()

    private enum Access { case checking, full, limited, denied }

    private struct DayGroup: Identifiable {
        let day: DayKey
        let assets: [PHAsset]
        var id: DayKey { day }
    }

    private let columns = [GridItem(.adaptive(minimum: 88), spacing: 2)]

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(day.startDate(in: .current).formatted(.dateTime.day().month(.wide).year()))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
                .safeAreaInset(edge: .bottom) {
                    Button("Browse All Photos", systemImage: "photo.on.rectangle") { choose(.browseAll) }
                        .buttonStyle(.bordered)
                        .frame(maxWidth: .infinity)
                        .padding()
                        .background(.bar)
                }
        }
        .task { await start() }
    }

    @ViewBuilder
    private var content: some View {
        switch access {
        case .checking:
            ProgressView()
        case .denied:
            ContentUnavailableView {
                Label("No Access to Photos", systemImage: "photo.badge.exclamationmark")
            } description: {
                Text("Allow access to see photos by the day they were taken, or browse all photos instead.")
            } actions: {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
            }
        case .full, .limited:
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12, pinnedViews: .sectionHeaders) {
                        if access == .limited {
                            Text("Only the photos you've shared with the app are shown. Allow full access in Settings to see them all.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal)
                        }
                        Button("Show Earlier Days", systemImage: "chevron.up") {
                            earlierDays += 7
                            fetch()
                        }
                        .frame(maxWidth: .infinity)

                        ForEach(groups) { group in
                            Section {
                                if group.assets.isEmpty {
                                    Text("No photos or videos")
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal)
                                } else {
                                    LazyVGrid(columns: columns, spacing: 2) {
                                        ForEach(group.assets, id: \.localIdentifier) { asset in
                                            Button { choose(.asset(asset.localIdentifier)) } label: {
                                                AssetCell(asset: asset, manager: imageManager)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                            } header: {
                                header(for: group.day)
                            }
                            .id(group.day)
                        }

                        if day.adding(days: laterDays) < DayKey.today {
                            Button("Show Later Days", systemImage: "chevron.down") {
                                laterDays += 7
                                fetch()
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .padding(.vertical)
                }
                // Opens on the day being filled, with the days before it just above.
                .onChange(of: groups.isEmpty, initial: true) { _, isEmpty in
                    if !isEmpty { proxy.scrollTo(day, anchor: .top) }
                }
            }
        }
    }

    private func header(for groupDay: DayKey) -> some View {
        HStack {
            Text(groupDay.startDate(in: .current), format: .dateTime.weekday(.wide).day().month(.wide).year())
                .font(.headline)
            Spacer()
            if groupDay == day {
                Text("This Day")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.tint.opacity(0.15), in: .capsule)
                    .foregroundStyle(.tint)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func choose(_ choice: DayPhotoChoice) {
        dismiss()
        onChoose(choice)
    }

    // MARK: - Loading

    private func start() async {
        switch await PHPhotoLibrary.requestAuthorization(for: .readWrite) {
        case .authorized: access = .full
        case .limited: access = .limited
        default:
            access = .denied
            return
        }
        fetch()
    }

    /// Fetches the shown days and groups them by the app's day, which honours the day
    /// start. The library's dates have no time zone, so the phone's current one is used,
    /// as Auto Import does.
    private func fetch() {
        let dayStart = AppSettings.dayStart
        let first = day.adding(days: -earlierDays)
        let last = min(day.adding(days: laterDays), DayKey.today)
        func boundary(_ key: DayKey) -> Date {
            key.startDate(in: .current).addingTimeInterval(TimeInterval(dayStart * 60))
        }

        let options = PHFetchOptions()
        options.predicate = NSPredicate(
            format: "creationDate >= %@ AND creationDate < %@ AND (mediaType == %d OR mediaType == %d)",
            boundary(first) as NSDate, boundary(last.adding(days: 1)) as NSDate,
            PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue
        )
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        let result = PHAsset.fetchAssets(with: options)

        var byDay: [DayKey: [PHAsset]] = [:]
        result.enumerateObjects { asset, _, _ in
            guard let date = asset.creationDate else { return }
            byDay[DayKey(date: date, timeZone: .current, dayStartsAt: dayStart), default: []].append(asset)
        }
        var all: [DayGroup] = []
        var key = first
        while key <= last {
            all.append(DayGroup(day: key, assets: byDay[key] ?? []))
            key = key.adding(days: 1)
        }
        groups = all
    }
}

/// One square tile: the thumbnail, the time it was taken, and a badge for a Live Photo
/// or video.
private struct AssetCell: View {
    let asset: PHAsset
    let manager: PHCachingImageManager

    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage?

    var body: some View {
        Color(.secondarySystemFill)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
            .clipped()
            .overlay(alignment: .bottomLeading) {
                if let date = asset.creationDate {
                    Text(date, format: .dateTime.hour().minute())
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.6), radius: 2)
                        .padding(4)
                }
            }
            .overlay(alignment: .topTrailing) {
                badge
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.6), radius: 2)
                    .padding(4)
            }
            .contentShape(.rect)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText)
            .task(id: asset.localIdentifier) { image = await loadImage() }
    }

    @ViewBuilder
    private var badge: some View {
        if asset.mediaSubtypes.contains(.photoLive) {
            Image(systemName: "livephoto")
        } else if asset.mediaType == .video {
            HStack(spacing: 2) {
                Image(systemName: "video.fill")
                Text(Duration.seconds(asset.duration), format: .time(pattern: .minuteSecond))
            }
        }
    }

    private var accessibilityText: String {
        let kind = asset.mediaSubtypes.contains(.photoLive)
            ? String(localized: "Live Photo")
            : asset.mediaType == .video ? String(localized: "Video") : String(localized: "Photo")
        guard let date = asset.creationDate else { return kind }
        return "\(kind), \(date.formatted(date: .omitted, time: .shortened))"
    }

    private func loadImage() async -> UIImage? {
        let side = 120 * displayScale
        let options = PHImageRequestOptions()
        // One callback only, so the continuation resumes exactly once.
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        return await withCheckedContinuation { continuation in
            manager.requestImage(
                for: asset, targetSize: CGSize(width: side, height: side),
                contentMode: .aspectFill, options: options
            ) { image, _ in
                continuation.resume(returning: image)
            }
        }
    }
}
