# CLAUDE.md

## Project

An iOS app for collecting one clip (photo, video or Live Photo) for every day of the year, then exporting a week, month, year or custom range as a single video. App name: TBD.

**Status:** prototype built (Live Photo capture, storage, playback, save to Photos); waiting on a real iPhone test before it is ticked off. Update this line as phases are completed.

**Key date:** Phase 0 should be usable by 1 January 2027, so a full year can be collected. If it slips, days are backfilled by importing Live Photos taken with the normal Camera app.

### Core requirements

1. Add a photo or video from the phone's library.
2. Support Live Photos, both imported and **captured in-app**. In-app capture must work even if Live Photos are turned off in the Camera app.
3. In-app captures stay out of the camera roll unless the user exports them.
4. Export all media that did not come from the camera roll back to it.
5. Export a week, month, year or custom range as a video, with a chosen length per clip.
6. Send a daily reminder at a time the user chooses.

### Product principles

- Native Apple polish matters. Prefer system components and behaviour.
- Private by default: no account or server in the iOS version.
- Exporting original media is always free.
- No watermark, including in the free tier.

## Stack

| Need | Use |
|---|---|
| UI | SwiftUI, minimum iOS 18 |
| Metadata | SwiftData |
| Media | Files in Application Support, referenced by relative path |
| Import | `PhotosPicker` |
| Camera | AVFoundation, `AVCapturePhotoOutput` |
| Live Photo playback and saving | PhotoKit (`PHLivePhotoView`, `PHAssetCreationRequest`) |
| Video export | AVFoundation composition |
| Reminders | UserNotifications, local only |
| Backup and sync (Phase 2) | CloudKit private database |
| Purchases (Phase 3) | StoreKit 2 |

Do not add third-party dependencies without asking.

## Architecture rules

- Keep models, date logic and export settings in a local Swift package with no UI imports, so they can be reused if the app goes cross-platform.
- Keep camera, photo library, export and notification code in separate services, not in views.
- Do not store photo or video data in SwiftData. Store relative paths, because the app container path can change.

## Data model rules

- **Day:** store the calendar day as a string (`2027-01-01`) as well as the capture timestamp. Never work out an entry's day from the timestamp later, as travel would move it.
- **One entry per day.** Enforce this in code, since CloudKit does not support unique constraints.
- **Origin:** each item is `inApp` or `imported`, with an optional `exportedAt` date. "Export everything not from the camera roll" uses these fields.
- **Media type:** `photo`, `video` or `livePhoto`. A Live Photo has two files, a still and a paired video.
- **CloudKit-ready from the start:** give every property a default or make it optional, make relationships optional, and do not use `@Attribute(.unique)`.

## Known pitfalls

### Live Photos
- Set `isLivePhotoCaptureEnabled` on the photo output, then set `livePhotoMovieFileURL` on each capture's settings.
- Live Photo capture is unavailable while an `AVCaptureMovieFileOutput` is in the session. Swap outputs when changing between photo and video modes.
- The still and video share a hidden identifier. Keep both original files unchanged, or they will not save to Photos as a Live Photo.
- Prefer HEIC. A developer has reported JPEG and MOV pairs failing to save on iOS 26.6.2: https://developer.apple.com/forums/thread/845589
- Sound needs microphone permission. Capture should still work if it is denied.

### Permissions
- `PhotosPicker` does not need full library access, so do not request it.
- Saving to the camera roll only needs add-only access.
- Required Info.plist keys: `NSCameraUsageDescription`, `NSMicrophoneUsageDescription`, `NSPhotoLibraryAddUsageDescription`.

### Notifications
- iOS keeps at most 64 pending local notifications per app.
- Phase 0 uses one repeating reminder.
- Skipping days already completed (Phase 2) needs a rolling batch of one-off reminders, refreshed when the app opens or an entry is saved.

### Video export
- Expect mixed orientations, HDR and SDR, stills, and clips shorter than the chosen length.
- Convert each entry to a standard segment (1080p, 30fps, SDR), cache it, then join the segments.
- The cache must be invalidated when the entry, clip length or export settings change.
- Test with a full year of entries. 365 clips at one second each is about six minutes.

### Data loss
- Deleting the app deletes its in-app media. Do not release publicly before backup works.
- Never delete original media without explicit user confirmation.

## Roadmap

### Prototype (do this first)
- [ ] One screen: take a Live Photo, store it, play it back, export it to Photos
- [ ] Confirm on a real iPhone that Photos shows it as a Live Photo

### Phase 0: usable by 1 January 2027
- [ ] In-app Live Photo capture
- [ ] Import a photo, video or Live Photo
- [ ] One entry per day in a simple calendar
- [ ] Daily reminder at a chosen time

### Phase 1: complete MVP
- [ ] Export a week, month, year or custom range with a chosen clip length
- [ ] Save in-app media to the camera roll, individually or all at once
- [ ] In-app video recording
- [ ] Replace, delete and backfill days
- [ ] Straight after the MVP: add the user's own music file to an export

### Phase 2: safe to rely on
- [ ] iCloud backup and sync
- [ ] Choose which part of a clip is used
- [ ] Skip the reminder if today is done

### Phase 3: polish and App Store
- [ ] Widget, streaks, date overlays, transitions, themes
- [ ] One-off unlock with StoreKit 2
- [ ] TestFlight, then release

### Phase 4: expansion (out of scope for now)
- [ ] Accounts and a backend
- [ ] Android, using either Skip or a separate Kotlin app. Decide at the time.
- [ ] Web viewer

Do not build ahead for Phase 4 beyond keeping the shared package free of UI code.

## Pricing (proposed, not final)

- **Free:** daily capture, Live Photos, reminders, week and month exports, exporting originals
- **One-off unlock, around £10-15:** year and custom-range exports, music, date overlays, themes
- **Subscription:** only if accounts and hosted cloud storage are added later

Users supply their own audio files. There is no licensed music library, and DRM-protected Apple Music tracks will not work.

**Main competitor:** 1 Second Everyday. The aim is to stand out through private in-app Live Photos, polish, and paying once with no watermark.

## Working on this project

- Make small, targeted changes that fit the existing code. Do not rewrite working code unless asked.
- Write clean code with meaningful comments that explain why, not what.
- Work on the current phase only, and tick off roadmap items when they are done.
- Unit test date logic, entry rules and export timing.
- Camera and Live Photo features must be tested on a real iPhone, as the simulator has no camera. Say clearly when something still needs a device test.
