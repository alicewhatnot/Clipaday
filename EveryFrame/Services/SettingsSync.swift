import Foundation
import os

/// Keeps the export settings the same on the user's devices, through iCloud's key-value
/// store. The app keeps reading and writing them in UserDefaults (`@AppStorage`); this
/// copies them to iCloud as they change and back when another device changes them. The
/// files they name (songs, Opening and Ending media) sync through iCloud Drive with the
/// clips (`MediaStore.syncedFolders`).
///
/// Last change wins. Settings that belong to one device (the reminder, the day start,
/// an unfinished export, layout preferences) aren't synced.
@MainActor
final class SettingsSync {
    static let shared = SettingsSync()

    static let keys = [
        AppSettings.exportDraft, AppSettings.exportPeriod, AppSettings.exportStartDay, AppSettings.exportCustomEndDay,
        AppSettings.exportClipLength, AppSettings.exportRatio, AppSettings.exportFraming, AppSettings.exportClipSound,
        AppSettings.timestampShown, AppSettings.timestampYear, AppSettings.timestampMonth,
        AppSettings.timestampPosition, AppSettings.timestampStyle, AppSettings.timestampFont, AppSettings.fontForAllText,
    ]

    private let cloud = NSUbiquitousKeyValueStore.default
    private let defaults = UserDefaults.standard
    private let log = Logger(subsystem: "everyframe", category: "sync")
    /// Set while copying from iCloud, so those changes aren't sent straight back.
    private var isApplying = false
    private var observers: [NSObjectProtocol] = []

    /// Call once at launch. iCloud's values win over this device's, except where iCloud
    /// has none yet, which are sent up.
    func start() {
        guard observers.isEmpty else { return }
        observers.append(NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: cloud, queue: .main
        ) { [weak self] note in
            let keys = note.userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String]
            MainActor.assumeIsolated { self?.pull(keys ?? Self.keys) }
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: defaults, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.push() }
        })
        cloud.synchronize()
        pull(Self.keys)
        push()
    }

    private func pull(_ keys: [String]) {
        isApplying = true
        defer { isApplying = false }
        var changed = 0
        for key in keys where Self.keys.contains(key) {
            guard let value = cloud.object(forKey: key) else { continue }
            if !Self.same(defaults.object(forKey: key), value) {
                defaults.set(value, forKey: key)
                changed += 1
            }
        }
        if changed > 0 { log.info("Took \(changed) export settings from iCloud") }
    }

    private func push() {
        guard !isApplying else { return }
        for key in Self.keys {
            let value = defaults.object(forKey: key)
            guard !Self.same(value, cloud.object(forKey: key)) else { continue }
            if let value { cloud.set(value, forKey: key) } else { cloud.removeObject(forKey: key) }
        }
    }

    private static func same(_ a: Any?, _ b: Any?) -> Bool {
        switch (a, b) {
        case (nil, nil): true
        case let (a as NSObject, b as NSObject): a.isEqual(b)
        default: false
        }
    }
}
