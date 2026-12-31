# CLAUDE.md

## Project

An iOS app for collecting one clip (photo, video or Live Photo) for every day of the year, then exporting a week, month, year or custom range as a single video. App name: **Clipaday** (one word, capital C only; the bundle ID and code keep `clipaday`).

**Status:** Phases 0 to 2 are built and tested on Viridis, and on iOS 18.6 in the simulator. Accessibility is done (see "Before release"). What's left before release is the App Store list under "Before release" and the Phase 3 unlock. The shared package is `ClipCore/` (see Running for how to test it).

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
- Confirmations are centred alerts, never confirmation dialogs anchored to a button.
- Accessibility settings change the app only while they're on: at accessibility text sizes, with Reduce Motion or Increase Contrast. Without them the app looks exactly as designed.
- Never lose work to a swipe or Close: a page with something unsaved or running asks first in a centred alert. Sheets use `confirmsDismissal(when:onAttempt:)` (`DismissGuard.swift`), which blocks the swipe and reports it. Export asks when an export is running or an editor has changes not kept with Done; Import when an import is running; the camera's Close while recording. Work that carries on by itself after its page closes (a day's import, Save to Photos) needs no alert.
- Give a selection haptic to every control that offers a choice (ranges, sliders, framing, month wheel, view toggle, theme, camera mode).
- Private by default: no account or server in the iOS version. The one exception is the Meta SDK, which measures ads and never gets clips or diary details.
- Exporting original media is always free.
- No watermark, including in the free tier.
- Colours come from the user's theme (Settings > Theme), defined in `Views/AppTheme.swift` with light and dark values: accent, canvas (page and form background, very light in light mode) and day fill. Read it with `@Environment(\.appTheme)` or use `.tint`; `Color.accentColor` only gives the asset catalog's plum, used before launch. Never hard-code a colour.

## Stack

| Need | Use |
|---|---|
| UI | SwiftUI, minimum iOS 18 |
| Metadata | SwiftData |
| Media | Files in the iCloud Drive container (`iCloud.me.gillbanks.clipaday`), or Application Support without iCloud, referenced by relative path |
| Import | `PhotosPicker` |
| Camera | AVFoundation, `AVCapturePhotoOutput` |
| Live Photo playback and saving | PhotoKit (`PHLivePhotoView`, `PHAssetCreationRequest`) |
| Video export | AVFoundation composition |
| Reminders | UserNotifications, local only |
| Backup and sync | SwiftData mirrored to the CloudKit private database for entries; iCloud Drive for media files, song copies and Opening/Ending media; iCloud key-value store for export settings (`SettingsSync`) |
| Purchases (Phase 3) | StoreKit 2 |
| Measuring Meta ads | Meta's SDK (`FacebookCore` only, the one third-party dependency), started at launch in `AppDelegate`, set up as in PocketFacts, with no tracking question. Its automatic logging reports installs, launches, purchases and crashes; its optional logging of screen titles and opened links stays off. App ID and Client Token are in `clipaday-Info.plist`; while either is empty it never starts |

Do not add third-party dependencies without asking.

## Architecture rules

- Keep models, date logic and export settings in a local Swift package with no UI imports, so they can be reused if the app goes cross-platform.
- Keep camera, photo library, export and notification code in separate services, not in views.
- Do not store photo or video data in SwiftData. Store relative paths, because the app container path can change.

## Data model rules

- **Day:** store the calendar day as a string (`2027-01-01`) as well as the capture timestamp. Never work out an entry's day from the timestamp later, as travel would move it.
- **Day start:** Settings has "Day Starts At" (midnight to 6am), also shown in Import's Auto Import section (`DayStartPicker`, the same setting). A clip taken after midnight but before it belongs to the day before. It applies when a day is decided (captures, imports, "today"); changing it never moves existing entries. Use `DayKey.today` and pass `AppSettings.dayStart` rather than `DayKey(date:timeZone:)` for anything the user took.
- **One entry per day.** Enforce this in code, since CloudKit does not support unique constraints.
- **Origin:** each item is `inApp` or `imported`, with an optional `exportedAt` date. "Export everything not from the camera roll" uses these fields.
- **Media type:** `photo`, `video` or `livePhoto`. A Live Photo has two files, a still and a paired video.
- **Library references:** a clip imported from the photo library is stored as a reference, not a copy (`PhotoLibraryMedia`), so it doesn't use iCloud space twice or sync through iCloud Drive. Its `mediaPath` (and `pairedVideoPath`) is `Library/<id>.<part>.<ext>`, pointing into a local cache in Caches that's never synced; the name holds the item's cross-device `PHCloudIdentifier` (base64url, prefixed `c`) and which resource it is, so `MediaStore.download` fetches a missing file back from Photos on any device with iCloud Photos, and every reader keeps working on files. The calendar uses the library's own thumbnail. Imports reference when they can (read access and a cross-device ID) and copy otherwise, as before; the picker is given `photoLibrary: .shared()` so it names the item. Deleting or replacing a clip only removes cache files, never the library item. A reference Photos can't give back (no access, iCloud Photos off, deleted) says so on its day page. In Debug, `-localReferences YES` references by local ID where there's no cross-device ID.
- **Display size:** store each item's display width and height after applying rotation metadata (EXIF orientation for stills, the track's transform for video), for captures and imports alike. Derive orientation from these values; never store it separately.
- **User rotation:** each entry has `quarterTurns` (0–3, clockwise), set from a day's Options menu. It's applied when showing (day, calendar, export preview) and exporting, and reset when the clip is replaced. Use `shownSize` for the shape the user sees. Saving to Photos keeps the original unrotated.
- **Clip sound:** each entry has `hasAudio` (nil until `AudioScanner` or the day page checks the file), `isSoundMuted` and `soundVolume` (default unmuted at 100%), set from the sound control on the day page and read as `soundLevel` (`SoundLevel` in ClipCore). Dragging to zero mutes; unmuting restores the volume from before the drag. They're applied wherever the clip plays with sound and in exports, never to the file, and reset when the clip is replaced. The calendar, gallery and thumbnails are always silent.
- **Moment:** each video or Live Photo entry has `momentStart` (seconds into its movie, nil for the middle), set on its day page by Choose the Moment (`MomentPicker`: the clip as a line from 0:00 to its end, with a small playhead that moves freely over the whole clip, since the clip length isn't known when it's chosen, starting at 0:00 when switched on; only the playhead moves, and the day page never mentions the clip length). Exports, the export preview, the Timeline's playback, clip sound and freeze-frame bookends use it (`ExportTiming.window(chosenStart:)`), moved back only as far as needed for a whole clip length to fit, as if the playhead were earlier; a clip no longer than the clip length is used whole. It's in the segment, sound and freeze-frame cache keys only when set (`ExportTiming.momentKey`), so older caches stay valid, and it's reset when the clip is replaced. While it's on, a Live Photo plays its movie in a player on the day page so dragging can show the moment.
- **CloudKit-ready from the start:** give every property a default or make it optional, make relationships optional, and do not use `@Attribute(.unique)`.

## Known pitfalls

### Live Photos
- Set `isLivePhotoCaptureEnabled` on the photo output, then set `livePhotoMovieFileURL` on each capture's settings.
- Live Photo capture is unavailable while an `AVCaptureMovieFileOutput` is in the session. Swap outputs when changing between photo and video modes.
- The still and video share a hidden identifier. Keep both original files unchanged, or they will not save to Photos as a Live Photo.
- Prefer HEIC. A developer has reported JPEG and MOV pairs failing to save on iOS 26.6.2: https://developer.apple.com/forums/thread/845589
- Clips have sound. Capture adds the microphone when access is allowed (`NSMicrophoneUsageDescription`), and records silent clips when it isn't; it never blocks capture. Imported files keep their audio track untouched, because changing an original would break a Live Photo's pairing.
- Use the one shared `LivePhotoCaptureService` rather than creating one per view, so there is never more than one session on the camera.
- The photo picker doesn't reliably report a Live Photo content type. Try loading `PHLivePhoto` first and fall back to a still only when there's no paired video.

### Permissions
- `PhotosPicker` itself needs no library access; read access is only asked for when an import tries to keep a reference.
- Auto Import and the day picker (`DayPhotoPicker`) read the library (`NSPhotoLibraryUsageDescription`), asked for only when used. With limited access they see only the shared photos and say so. Choose Photos uses `PhotosPicker`, then asks for read access so its items can be kept as references; refused, they're copied, which needs no access.
- Saving to the camera roll only needs add-only access.
- Required Info.plist keys: `NSCameraUsageDescription`, `NSMicrophoneUsageDescription`, `NSPhotoLibraryAddUsageDescription`, `NSPhotoLibraryUsageDescription`. `clipaday-Info.plist` also sets `ITSAppUsesNonExemptEncryption` to NO (only Apple's standard encryption), so App Store Connect doesn't ask about export compliance for each build.
- A day's clip with sound plays it straight away through `.playback` with `.mixWithOthers` (`AudioSessionService.useForDayClip`), so it's heard with the silent switch on without stopping the user's music; through `.ambient` it was silent until the volume was touched. Other autoplay (the export preview without a song) uses `.ambient`; playback the user starts, like the music timeline, uses `.playback`.
- `PHLivePhotoView` can only mute, so a Live Photo with sound plays its paired movie in an `AVPlayer` on the day page.
- `hasAudio` is only set from a file that could be read: `MediaInspector.hasAudio` gives nil for an unreadable file (moving into iCloud, downloading), so it's checked again later. Never record false for a read error, or the clip loses its sound and controls for good. A clip with no sound track says "No sound was recorded with this clip" on its day page.
- A clip's sound is its first enabled audio track (`ClipSoundTrack`). iPhone videos can carry a disabled spatial-audio copy; mixing every track would play the sound twice.
- Touching a day's sound control (unmuting or dragging the volume) switches to plain `.playback`.

### Gestures
- The month grid isn't a scroll view: its days are plain buttons under a swipe gesture, so nothing cancels a day's tap when the finger moves. `TapIntent` (ClipCore) does: the grid's drag starts at touch-down, a touch that moves more than 10 points is a swipe and opens nothing, and a touch within 0.35 s of the month changing only stops it. Days in scroll views (the gallery) rely on the scroll view, which already cancels taps.
- On the day page only a horizontal swipe that starts on the clip (or an empty day's placeholder) changes day (`daySwipeArea()`, with `DayPager` passing the change down as `\.daySwipe`). Never put the swipe on the whole page: dragging the volume slider changed day.

### Import
- Chosen photos are placed by their own metadata (EXIF `DateTimeOriginal` with its offset, or the QuickTime creation date), so the day is the one they were taken on, wherever that was.
- Auto Import finds candidates by the library's `creationDate`, which has no time zone, so it works out the day in the phone's current time zone.
- Auto Import never replaces a clip. Choose Photos replaces filled days only after confirmation, warning when an in-app clip that isn't in Photos would be lost.
- Keep the import summary a fixed size: counts, plus missing or failed days grouped into runs. A year can be 365 items.

### Notifications
- iOS keeps at most 64 pending local notifications per app.
- Reminders are a rolling batch of up to 60 one-off notifications (`ReminderPlan`), one per day without a clip, identified as `reminder-yyyy-MM-dd`. `ContentView` refreshes the batch when the app comes to the front or the entries, reminder time or day start change. A reminder before the day start belongs to the day before.
- If the app isn't opened for 60 days the reminders run out. That's accepted.
- Tapping a reminder opens the camera via `AppRouter`, or today's page if today already has a clip.

### Music
- A song is the user's own file or a built-in one. Never alter the user's file: trimming its start, delaying it, looping, fades and cutting it off at the video's end are all done in the mix.
- Built-in songs are in `Resources/BuiltInMusic` with their catalogue `BuiltInSongs.json` (name, file, BPM, exact duration). Each was cut from its source MP3 at the encoder delay (1105 samples) to a whole number of beats so it loops without a gap, then encoded to AAC with `afconvert` (which writes gapless priming info). Piano was cut at 144 s (204 beats), where its opening comes back sample for sample. Senses has no part that repeats exactly, so it's only trimmed at the start and marked `"loops": false` in the catalogue, giving it a fade between loops (`Song.loopsSeamlessly`). A built-in `Song` has `knownBPM` set (`isBuiltIn`); its tempo can't be edited, and its file is never deleted.
- Track positions live in `TrackLayout` (ClipCore): `clipsStart` (where Days start; the Opening or black before it) and `songOffset` (negative cuts off the song's start, positive starts it later). The video and music end at the End line, `endPadding` after Days. With the Opening off, at least one track starts at 0:00: `closeGap()` moves both back together after a drag; with it on, the Opening fills the space instead. Songs shorter than the video are allowed; never change the clip length for one. Looping (`MusicSettings.loopsSong`, Timeline > Loop Music, or the button on the "Music ends" note) repeats it to the End line, each repeat fading into the next over `loopFade` (none for built-in songs, a second for the user's own). `MusicSchedule` (ClipCore) lays out the repeats and every fade's level, and `SoundMix` follows it with volume ramps; repeats that overlap alternate between two tracks. The End line's 10 s reach counts a single play, so turning looping on never moves it. The loop option always shows once there's a song, and its state comes from where one play ends (`TrackLayout.loopNeed`), against the content end (the end of the Ending, or of Days without one) and the End line: reaching the End line greys it out ("Music doesn't need looping, as it lasts for the whole video."), showing off while the user's choice is kept in `loopsSong` and comes back once it matters (`loopsSong(forVideoEnd:)` decides whether it repeats); ending after the content but before the End line offers it with no warning; ending before the content end shows the "Music ends at…" note unless looping is on. Every music-length note and alert (`TimelineEditorView.musicEndsEarlyNote`) follows this, live.
- Dragging and zooming only redraw the visible part of the timeline (cuts and waveform columns on screen), so a year of clips stays smooth. The preview's sound is rebuilt when a drag ends, not during it.
- With a BPM, clip length is `beats × 60 / BPM` (`Tempo`), stored exactly, never rounded to a tenth. In beats the slider steps in half beats, for slow songs. With a tempo, the Clip Length value is a menu (no extra row): Beats or Seconds (`clipsInSeconds`, for an exact length, with a warning under the slider that clips won't change in time with the music). Clip lengths use `clipBPM` (twice the tempo, or none in seconds), while fades, the Ending's default and snapping keep the song's own beats. A song, tempo or unit change never leaves it under one whole beat (`clipLengthAfterTempoChange`); half a beat is only ever chosen on the slider.

### Opening, Days, Ending and the End line
- **Names**, in the UI and code: the **Opening** (before the daily clips), **Days** (the daily clips), the **Ending** (after them) and the **End line** (where the video and music stop). Opening and Ending are both a `Bookend` (ClipCore `Bookends.swift`) inside `MusicSettings`, which holds the whole timeline for one export.
- **What's remembered:** every export setting is saved as it changes and kept after exporting, leaving Export and closing the app, so the user can come back, tweak and export again: the draft (`AppSettings.exportDraft`, `MusicSettings` as JSON: song, BPM, looping, fades, sound levels, timeline positions, End line, Opening and Ending with their text, fonts and media), the period and its days (`exportPeriod`, `exportStartDay`, `exportCustomEndDay`), shape, Fit/Fill, clip length and the date settings. Only Reset to Defaults, or the user's own changes, clear them. Reset to Defaults returns every one of them to its default, including Date on Clips (shown, month, year, position, style, font) and "Use for All Text"; the Simple / Advanced Timeline preference isn't an export setting and stays. If a song or custom media copy has gone, only that is dropped (`withoutMissingSong()`) and a "Some Files Are Missing" alert says what, keeping the rest. A new period chosen by the user starts at its default day (set in the picker's binding, so restoring doesn't reset it). Song and media copies no draft uses are cleared when Export opens (`removeAll(keeping:)`), once they're a week old, since the folders are shared with the user's other devices.
- **Sync:** the export settings sync between the user's devices through iCloud's key-value store (`SettingsSync`, started at launch after `prepareCloud`): it mirrors the keys in `SettingsSync.keys` between UserDefaults and iCloud, iCloud winning at launch and the last change winning after. Device-only settings (reminder, day start, an unfinished export, layout preferences) aren't synced. Song and Opening/Ending media copies live in `MediaStore.syncedFolders` beside the clips; a copy in iCloud but not downloaded isn't missing (`MediaStore.exists`) and is downloaded before it's read. Needs the `ubiquity-kvstore-identifier` entitlement.
- **Opening:** fills 0:00 to the start of Days by default (`isOpeningJoined`), so it resizes as Days move. In Advanced, its grip (on its left edge) shortens it, leaving black from 0:00 before it (with the song playing); dragging back to 0:00 joins them again, and it can't pass 0:00 (a light haptic). A dragged Opening or Ending is never shorter than a beat (half a second without a tempo, `TrackLayout.minimumBookendLength`), so it can always be grabbed again; with less room, it fills the room. Shortened, it keeps its length (`openingLength`) as Days move right, and is cut short if Days move into it. Turning it on joins it. Turning it on with Days at 0:00 moves Days and the song right by 4 clips together (`openingAddedSpace`), revealing a cut-off song start; with space already there, it fills it. It stays 4 clips when the clip length changes until the user moves Days. At 0:00 it hides but stays on, and its row says "Hidden" (the Opening editor still says "Move Days right to show the Opening"). Off removes only the space it added.
- **Ending:** starts right after Days; 6 beats, or 3 s without a BPM. Joined to the End line by default (`isEndingJoined`), so moving the line resizes it. Its grip shortens it; dragging back to the line joins them again; it can't pass the line (a light haptic and the line's handle lights up). Shortened, it keeps its length unless the line pushes it shorter. Space after it is black with the song playing. The End line can't go before the end of Days, where the Ending hides but keeps its settings. Everything after Days moves with Days.
- Each has a background (freeze frame, the first visible frame of the first clip or last of the last; black; or a photo or clip from Photos or the user's days, handled like a day for shape, Fit/Fill and rotation, holding its last frame or trimmed), optional centred text (`BookendTitleView`, white with a dim and shadow, wrapping and shrinking inside safe margins) in a chosen font (a Font row under the text) and a fade from or to black, text included (`FadeOption`). Turning either on turns its text on (unless the user set that switch). The Opening's is prefilled for every period (the month, the year, or the week's or custom range's dates) and follows the period until edited (`isTextEdited`). The Ending's starts empty with a hint that's never exported, so nothing shows until something is typed.
- Fades longer than the segment are hidden; a segment shorter than its fade fades for its whole length. Fades and untouched default lengths convert when a BPM is added, removed or changed. "Fade Music Too" (on for the Ending, off for the Opening) ramps the song; the fade-out ends at the End line.
- `ExportComposer.compose` lays out the frames (Opening, black lead, Days, Ending, black tail) and the bookend sounds for the export, the export preview and `TimelinePlayer` alike, so they match. Opening and Ending render as their own cached segments (`BookendPlan.cacheKey`, `b1`), so changing them never re-renders a day.

### Fonts
- The Opening's text, the Ending's text and the date on clips each have a font (`TextFont` in ClipCore: the system's designs and fonts that come with iOS, so nothing is bundled; the app hides any a device lacks). The Opening's and Ending's are in their `Bookend`, the date's in `AppSettings.timestampFont`.
- The font list (`FontPickerView`) shows each font with the text it will set (the Opening's words, or the first day's date), and a tap chooses it and goes back. "Use for All Text" (`AppSettings.fontForAllText`) applies a choice to all three.
- A font is part of the segment and bookend cache keys only when it isn't the system's, so segments cached before fonts stay valid.

### Video export
- Expect mixed orientations, HDR and SDR, stills, and clips shorter than the chosen length.
- Fit and Fill are placed by `Framing.placement` (ClipCore) for each clip on its own shown size, in the renderer and the preview alike: Fit scales to fit inside, centred, with the blurred background filling the bars (above and below a wide clip, at the sides of a tall one); Fill covers and crops the overflow. In the preview, each clip's video has its own player layer framed at that placement from its poster's shape; left to `AVPlayerLayer`'s gravity, a new clip was drawn stretched across the frame.
- Convert each entry to a standard segment (30fps, SDR, sized from the chosen export ratio), cache it, then join the segments.
- Frames are read with `AVAssetReader` and rotated by hand from the track's preferred transform, so rotation is applied exactly once. End each segment's writer session at its frame count, or the last frame loses its duration when segments are joined.
- The cache key must include the entry, its rotation, its segment's frame count, export ratio and Fit/Fill choice, so changing any of them invalidates it (now `v5`).
- Cuts come from `ClipTimeline`: cut i is at `clipsStart + i × clipLength`, rounded to a frame only then, so segments can differ by a frame and nothing drifts. Never add up rounded lengths. The Opening, or black frames, fill any time before Days start.
- Sound: each clip's sound is cached on its own (`ExportSettings.audioCacheKey`, 48 kHz PCM at full volume, from the same middle stretch as its picture, with ~10 ms fades at each cut against clicks). `SoundMix` lays them out with the song, applies volumes (clip level × the export's clip sound) as an audio mix, and encodes once to AAC; the video segments are then joined passthrough with it. Changing a volume never re-renders a segment. Keep every `AVURLAsset` alive until its track is inserted into a composition, or the insert fails with -12780.
- Each clip uses its middle part, or its chosen moment (`ExportTiming.window`). A clip shorter than the chosen length is used whole and holds its last frame, so every segment is exactly the clip length; Export warns when any clip in the range will freeze. Bump the cache key version when this changes (now `v3`).
- Clip length is a slider from 0.1 to 3 seconds in 0.1 s steps. `ExportSettings` snaps it to a tenth, so float noise from the slider never changes the cache key.
- Test with a full year of entries. 365 clips at one second each is about six minutes.
- Keep the export screen and Timeline smooth with a year of clips:
  - **The export screen** redraws for every change made in its editors. Its clips (`ExportItemsCache`, rebuilt only when an entry or the period changes) and the layout of the Opening, Days and Ending are kept between redraws, and views key their work on `itemsVersion` rather than on every clip. The preview's key is fixed while an editor is open.
  - **The Timeline** edits a working copy and hands it to the export screen once changes pause for 0.2 s, or when it closes; a change from elsewhere (the Music editor, Back's Discard) cancels the pending copy.
  - **Clip lengths** (`MediaDurations`) and opened sound tracks (`SoundSources`, checked against each file's modification date) are read several at a time and remembered. `SoundMix.build` runs off the main thread.
  - **Media path lookups** (`MediaStore.url`) never touch the disk: they run for every clip on every redraw.
  - **The export** fetches the next two clips while one renders (only those not already cached), and renders each clip's picture and sound together.
- Export Video's note suggests the user's most powerful device (an M-series Mac or iPad) for exports of over 60 clips, except on a Mac.

### Orientation
- The filming preference (Horizontal or Vertical) is a default, never a restriction. Changing it must not alter existing entries.
- Captures must have the correct orientation even with the iPhone's rotation lock on. Use `AVCaptureDevice.RotationCoordinator`, which follows the physical device rather than the interface.
- Never crop or rotate original files. Rotation is metadata; cropping only happens when rendering an export.

### Data loss
- Without iCloud, deleting the app deletes its in-app media. Do not release publicly before backup is tested on devices.

### iCloud
- The bundle ID is `me.gillbanks.clipaday`; the iCloud container is `iCloud.me.gillbanks.clipaday`. `clipaday-Info.plist` (outside the synced folder) adds `UIBackgroundModes` for CloudKit pushes.
- `MediaStore.prepareCloud()` runs at launch: it finds the container off the main thread and moves local files in. Call `MediaStore.download(_:)` before reading any media file, because a synced or evicted file may only be in iCloud.
- Two devices can add a clip for the same day before syncing. Use `onePerDay()` / `Entry.preferredOrder` so every screen picks the same entry (earliest capture), and let the user keep one from the day page. Never delete the other without confirmation.
- The CloudKit schema becomes additive only once deployed to production: new properties need defaults, and never rename or remove one.
- Never delete original media without explicit user confirmation.

## Roadmap

### Prototype (do this first)
- [x] One screen: take a Live Photo, store it, play it back, export it to Photos
- [x] Confirm on a real iPhone that Photos shows it as a Live Photo

### Phase 0: usable by 1 January 2027
- [x] In-app Live Photo capture
- [x] Import a photo, video or Live Photo
- [x] One entry per day in a simple calendar (or a 4-wide gallery of clips, toggled beside the month strip and remembered), with a snapping month strip above it: the centred month is shown, others greyed out, a haptic tick per month, at least five years back
- [x] Home page:
  - Top row: the month wheel, fading out before the calendar/gallery toggle on its right.
  - Calendar: a fixed six-week size, with Incomplete Days and Today under it, then the stats just below: month and year progress bars (how far through the month and year we are, both in the accent) taking two thirds of the width, and a clip count on the right that switches between this year and this month when tapped.
  - Gallery: each month with at least one clip shows all its days so far, gaps as empty squares that open the day. Months with no clips are left out; picking one on the wheel goes to the nearest earlier month with clips.
  - The Add / Replace Today's Clip button is a pill, 16pt from the bottom and three times that from the sides, with no bar behind it.
  - Settings has Show Button Labels (on by default) for the top buttons.
- [x] Daily reminder at a chosen time
- [x] Filming orientation preference:
  - One onboarding screen, "How do you usually film?", with Horizontal and Vertical. Save the choice and make it editable in Settings.
  - In the camera, show a small, unobtrusive rotate hint when the phone doesn't match the preference. Never block capture.
  - Store display width and height for every capture and import (see Data model rules).

### Phase 1: complete MVP
- [x] Export a week, month, year or custom range with a chosen clip length, 0.1–3 s
- [x] Save in-app media to the camera roll, individually or all at once
- [x] In-app video recording
- [x] In-app plain photos: the camera's modes are Live Photo (default), Video, Photo. Photo uses the same photo output with no movie, so switching from Live Photo is instant; the still is HEIC where the camera supports it
- [x] Settings > Photos > Delete Clips: deletes every clip between two days (default the last seven, today included), or All Clips whatever the date. A centred alert confirms, saying how many in-app clips aren't in Photos and would be lost, and that it reaches other devices through iCloud. Clips from the library stay in Photos
- [x] Export ratios:
  - Horizontal: 16:9, 4:3, 3:2, 1:1. Vertical: 9:16, 3:4, 2:3, 1:1.
  - Ratios matching the preference show as "Recommended"; the rest go under "Other shapes" with a neutral note such as "Crops a lot". No red or warning styling.
  - Default to 4:3 for horizontal and 3:4 for vertical.
  - Live preview, with Fill (crop, default) and Fit (blurred background).
  - Segment size follows the chosen ratio; the ratio and Fit/Fill are part of the cache key.
- [x] Replace, delete and backfill days
- [x] Import screen:
  - Auto Import for a week, month or year from a Starting day, or a custom range. Like Export, the range runs a whole period from that day and never past today; unlike Export, the day starts at the first day of the current week, month or year (`ExportRange.importStart`), and changing the period resets it. Never replaces a clip. A second step chooses All Photos or one album (remembered) and confirms before anything is added.
  - Choose Photos: a batch, each placed on the day it was taken, replacing filled days after confirmation.
  - Add to One Day: opens `DayPhotoPicker` on the photos taken that day (by the day start, with nearby days around it and times shown), with "Browse All Photos" falling back to the system picker. The day page's Import and Choose from Library use it too.
  - When a day has several, the media order (default Live Photo, Video, Photo) decides, then the first taken that day; with Closest to a Time on (Plus, off by default, `AppSettings.importUsesPreferredTime`), the one taken nearest a chosen time (default 14:00) instead. Without Plus the switch reads off whatever was saved.
  - The summary stays a fixed size, with missing days grouped into runs.
- [x] Export screen (`ExportView`, built on `feature/export-flow`; checked in the simulator): one screen with a pinned preview and total length, then Period; Shape and Date on Clips; Timeline (with a line explaining it); Music and Length of Each Clip; Opening and Ending (each a switch and a summary); Reset to Defaults. Export Video is always visible at the bottom: a default export is still two taps from home. Rows open editors. Done keeps the changes and goes back to where the editor was opened from (the export screen, or the Timeline for Music, Opening and Ending). Back goes back without them, after a centred "Discard Changes?" alert if anything changed (a snapshot is taken as each editor opens).
- [x] Export preview: plays the Opening, the range's clips and the Ending in turn as the export will (middle of each clip, chosen length, shape, Fit/Fill, rotation, date and fades), showing the first clip's first frame while loading. With a song it plays the song too (`SoundMix`, song only; the clips play their own sound) and keeps time by it, so the picture never drifts from the music. With a song it uses `.playback`, as the Timeline does, so the music is heard with the silent switch on; without one it stays `.ambient`. It pauses while an editor is open. Small by default beside the length, with a button to make it large (`PreviewSizeButton`); large, a tap anywhere makes it small. A mute button silences the preview. It starts muted, and opening any editor mutes it again, so Export never plays sound by surprise; unmuting switches to `.playback` so it's heard with the silent switch on
- [x] Opening and Ending: see "Opening, Days, Ending and the End line".
- [x] Timestamp on exports: the year on top (optional, and only with the month on), the date below ("22 Dec" or "22nd December"; "22" or "22nd" with the month off), in any corner, or off, with its style and font in a Style section. Drawn by `TimestampOverlay` in both the preview and the renderer, and part of the cache key. Proposed as part of the paid unlock in Phase 3.
- [x] Clip sound: videos and Live Photos record and keep their sound, with a mute button and volume slider on the day page, used in previews and exports (built on `feature/clip-sound-and-music`)
- [x] Music (built on `feature/clip-sound-and-music`):
  - Export > Music opens the Music editor (`MusicEditorView`): song, tempo and fades. Without a song it lists the built-in songs with their BPM and a play/pause button each (`SongPreview`, `.playback`), under Add Your Own Song; tapping one uses it, its BPM shown greyed out. Removing a song asks first in a centred alert. Fade In and Fade Out (`songFadeIn`, `songFadeOut`; beats with a BPM, seconds without) apply where the music starts and stops, combined with the Opening's and Ending's "Fade Music Too". Your own song is chosen with the Files picker and copied into the synced Music folder (`MusicLibrary`, iCloud Drive beside the clips, or Application Support without iCloud), shown by its title and artist (or tidied file name), and can be replaced or removed. Copy-protected and unreadable files get a clear message.
  - An optional BPM (20–300, the user's decimal style) with a "?" popover and a "Look up this song's BPM" search that opens Safari with the user's own search engine (`x-web-search://?query`), or the web search in the default browser if that can't open.
  - Clip length is one stored value (`AppSettings.exportClipLength`) shown by the export screen's and the Timeline's sliders (`ClipLengthControl`). With a BPM it steps in whole beats, "2 beats (1.04s)"; a new tempo moves it to the nearest beat and says so; removing it rounds to a tenth. The exact value is stored.
  - `MusicSettings` (song, BPM, track positions, Opening, Ending, sound levels) is the saved draft (see "What's remembered").
  - Timeline editor (`TimelineEditorView`, from the export screen's Timeline row; works without music, with an "Add Music" lane in place of the song): Days as one block with a mark per cut (every nth when zoomed out), the song's waveform (`WaveformService`, read off the main thread and cached), a ruler that labels from minutes to hundredths, and an overview bar (`TimelineOverview`) with both tracks in miniature, the playhead and a draggable highlight. Both cover the whole project (`TrackLayout.projectRange`, from a cut-off song's start to whichever ends last), with the space outside the video shaded and firm lines at 0:00 and the end. Zoom with the magnifier buttons (hold to repeat; around the playhead if visible), pinch on either, or double-tap the bar to fit everything. It opens on Days, centred and filling at least 30% of the width (`TimelineViewport.frame`), or on the fitted view if that already gives them more. Zoomed in, the view can run up to half a screen past either end of the project (`overscroll`), so Days at 0:00 can still be centred; the overview's highlight is the part of the project on screen. Zooming never changes a time.
  - A Simple / Advanced switch at the top, under a line saying what each does (`AppSettings.timelineSimple`; Advanced by default). Simple (`SimpleTimelineView`) keeps the preview row and shows only the song, as rounded bars on seven set heights (after a song code, scaled to the song's own quiet-to-loud range), sliding under a fixed box outlined in the accent. The box is the whole video, 0:00 (the Opening's start if there is one) to the End line, scaled to fit the width; the part of the song inside it is what plays, and playback's needle crosses it from left to right. Only `songOffset` changes: the song can be dragged up to 5 s past the line (`SimpleTimelineView.lead`) to start after the video, catching at 0:00 but not on beats there; the End line is only pulled in if the song no longer reaches it. Both modes edit the same `MusicSettings`, so each shows the other's changes. A scroll settles (`SongSnap`, a scroll target behaviour) on a strong hit, otherwise the nearest beat. In Simple, Done shows the "Music ends at…" note as a "Music Ends Early" alert (Loop Music, Done, Keep Editing). A tap on Simple's track moves playback there, carrying on if it's playing. On the export screen, a song that ends early is noted above the Timeline row (with Loop Music), and Export Video asks first in a "Music Ends Early" alert (Loop Music and Export, Export Anyway, Cancel).
  - The Opening and Ending are striped, labelled bars on the Days track and in the overview; tapping one opens its editor. Each has a grip on its outer edge: the Opening's left, the Ending's right.
  - The video ends just after Days (or the Ending) by default; the End line's flag on the ruler drags it later (`MusicSettings.endPadding`, black with the music carrying on), snapping to the end of Days, the song's end and whole beats. It reaches at most 10 s past whatever finishes last (Days, a shortened Ending or the song; `TrackLayout.maxVideoDuration`), stopping there with a tick, and is pulled back if the song is moved earlier.
  - The clip preview opens small, with a button beside it to make it large; large, a tap anywhere (or its corner button) makes it small. "Start at Playhead", a one-line button half the panel's width, sits straight under the overview bar, with no hint above it (the export screen's Timeline row has the explanation). It keeps the user's zoom, only scrolling if the new start is off screen.
  - A tap on the song opens the Music editor. While the Opening or Ending is off, a dashed "Opening" hint before 0:00 and "Ending" hint after the End line turn it on (the view leaves room for them).
  - Days snap (`TrackLayout.daysSnap`) to a strong hit in the song, then to a beat of the song as placed (with a BPM), and gently to 0:00 with the Opening on, within about 8 points but never more than 0.08 s, so they don't lock onto every beat when zoomed out. Each new snap gives a light tick.
  - Playback (`TimelinePlayer`), with Restart beside Play (back to 0:00 and playing, in both modes), plays the export's own mix from `SoundMix`, with the clip at the playhead shown beside it, and follows the playhead until the user scrolls.
  - Start at Playhead (works while playing), snapping to a strong waveform peak with a light haptic (the song also snaps back to 0:00 when dragged near it); fine placement is by zooming in, Sound Levels for Clips (default 20% with music, 100% without, times each clip's own) and Music, and a neutral note when the song ends before the video.

### Phase 2: safe to rely on
- [x] iCloud backup and sync
- [x] iPad layout (the calendar fits any screen, and the camera preview follows the iPad's orientation). Macs can run the iPad app but aren't a target.
- [x] Skip the reminder if today is done

### Before launch: features (planned from 31 December 2026)
- [x] Choose the moment: see "Moment" under Data model rules.
- [x] Exports that survive leaving the app: on iOS 26 an export is a `BGContinuedProcessingTask` (`ExportBackgroundTask`, identifiers `<bundle id>.export.*` in `clipaday-Info.plist`), so iOS keeps it running in the background with its own progress indicator; earlier iOS, or if it's turned down, gets the usual short burst of extra time. Without the GPU entitlement (not added), frames are drawn on the CPU while the app is in the background (`ExportService.rendersOnCPU`). `AppSettings.exportUnfinished` stays set when an export is stopped other than by the user's Cancel (iOS ending it, the app closing, an error), and Export Video becomes "Carry On Exporting" with a note; rendered segments are cached, so it skips them.
- [x] Export cache housekeeping: Settings > Storage (`CacheSettingsSection`) shows the space taken by rendered clips, clip sounds and waveforms, Openings and Endings, exported videos and clips fetched from Photos, with a bin on each row to clear just that one, and Clear All, each behind a centred alert. `ExportCache` measures, clears (never while an export runs) and trims at launch: anything unused for 30 days, and unfinished `.partial.` renders after a day (`CachePolicy`). A cache hit goes through `ExportCache.use`, which marks the file as used. Rendered Openings and Endings are named with `bookend-` so they can be told apart. All are in the system Caches folder, which iOS can also purge when space is low.

### Phase 3: polish and App Store
- [ ] One-off unlock with StoreKit 2, with a Restore Purchases button (Apple requires one). Built (see "Plus"); still needs the in-app purchase created in App Store Connect and a sandbox purchase on a device.
- [x] Rating prompt: Apple's own (`requestReview`; the store doesn't allow a custom "Enjoying it?" screen before it), once 30 clips (any days) and one finished export are reached (`ReviewPolicy` in ClipCore, `ReviewPrompt`), at most once per app version. Checked when an export finishes and back on the calendar with nothing open. iOS also limits how often it appears.
- [ ] TestFlight, then release
- Nice to have, not needed for launch: a widget, transitions. No streaks: any day can be filled in later, so a streak would work against the app.

### Before release: App Store and accessibility

Everything here is needed before the app goes on the store, alongside the Phase 3 unlock.

**Testing**
- [x] Test everything built in Phases 0–2 on Viridis and tick it off in the roadmap above.
- [x] Test iCloud backup and sync across two devices (see Data loss: no public release before this).
- [x] Test on iOS 18: run on an iPhone 16 Pro simulator with iOS 18.6 (home, Settings, Import, Export with a full export, the day page). The photo access prompt couldn't be answered from the command line there.

**App Store requirements**
- [x] App icon: `clipaday/clipaday.icon` (Icon Composer), set by `ASSETCATALOG_COMPILER_APPICON_NAME = clipaday`; Xcode makes the flat images for iOS 18 from it. Edit it in Icon Composer rather than exporting sizes. It's being made from Flaticon icons (free licence, credit required): keep the credits in Settings > Acknowledgements (`AcknowledgementsView`) and on the web home page (`pages/index.html`) in step with the icons used.
- [x] App name: Clipaday, shown on the Home Screen (`INFOPLIST_KEY_CFBundleDisplayName`), in the app, exported file names and the web pages. Use the same name in App Store Connect.
- [x] Privacy manifest (`clipaday/PrivacyInfo.xcprivacy`): declares UserDefaults and file-date use. Meta's SDK brings its own manifest for what it collects.
- [ ] Privacy policy page and its URL: clips stay on the device or in the user's own iCloud; Meta gets installs, launches, purchases and crashes.
- [ ] App Privacy details in App Store Connect: with the Meta SDK configured, no longer Data Not Collected. Declare Device ID, Product Interaction, Purchase History, Crash Data and Other Data.
- [x] Settings' Backup section warns clearly when iCloud is off that deleting the app deletes clips taken in it.
- [ ] Store screenshots and description.
- [ ] Logo design (for the app icon and the store).
- [ ] Advertising plan (optional for launch).

**Wording**
- [x] Export: the range's date is "Starting", and the range starts on it rather than covering the calendar week, month or year that contains it. A week from a Wednesday runs to the next Tuesday; a month from 15 March runs to 14 April (from 31 January, to the end of February); a year from 15 March 2026 to 14 March 2027. It never runs past today. Until the user picks a day, it starts at the last full period: the previous week's first day, the 1st of last month, or 1 January last year (`ExportRange.defaultStart`).

**Accessibility**
- [x] Larger text sizes: at accessibility sizes the home page and day page scroll (`ScrollsWhen`), the home stats stack, the month wheel grows and onboarding scrolls (`ViewThatFits`). Pinned panels cap their text (Export's preview and bar at xxxLarge, the Timeline panel at the default) so the form keeps its room; the bottom button stops at accessibility1, and day numbers at xxxLarge to fit their squares. Nothing changes below the accessibility sizes.
- [x] Reduce Motion: the day page opens clips paused on their first frame with a play button, and Live Photos stay still (touch and hold plays them); changing day or month fades instead of sliding. The export preview already respected it.
- [x] VoiceOver: Next Day and Previous Day actions, and the three-finger scroll, on the day's clip (`daySwipeArea()`).
- [x] VoiceOver: the gallery's month headings and the calendar's month title are headings.
- [x] Contrast: with Increase Contrast on, the accent is darkened in light mode (lightened in dark) until it reaches 4.5:1 (`Contrast` in `AppTheme.swift`), which fixes Orchid's white button text; empty days are stronger, and future days, faded days and the other months on the wheel less faint. Unchanged otherwise.
- [x] Onboarding's icons scale with the text size (`@ScaledMetric`, 56 points at the default).

### Phase 4: expansion (out of scope for now)
- [ ] Accounts and a backend
- [ ] Android, using either Skip or a separate Kotlin app. Decide at the time.
- [ ] Web viewer

Do not build ahead for Phase 4 beyond keeping the shared package free of UI code.

## Future ideas (out of scope for now)

- Creative transitions between clips
- Tap tempo
- Automatic BPM detection
- Share sheet straight after an export, beside Save to Photos (check first whether it's already there)
- Export quality: a 4K option, or a smaller size for messaging
- Localisation: strings already use `String(localized:)`
- A short note per day
- "On this day" from past years
- Camera controls: front/back switch and flash, if not already there

## Plus (the one-off unlock)

- **Name and price:** "Plus", product ID `me.gillbanks.clipaday.plus`, a non-consumable. The price (planned £4.99) is set in App Store Connect; the app only shows `Product.displayPrice`. `Products.storekit` at the repo root tests it from Xcode (Edit Scheme > Run > Options > StoreKit Configuration).
- **What's in it** (`PlusFeature` and `PlusPolicy` in ClipCore): a custom Auto Import range, the import's Closest to a Time switch, Day Starts At other than midnight, the daily reminder, week, month and custom export periods (a year is free), Date on Clips, a tempo for the user's own song (built-in songs keep theirs free), the user's own photo or clip behind the Opening or Ending, and the Opening's text changed from what it's given or any Ending text. Everything else is free, including exporting originals; no watermark ever.
- **Try before buying:** export features can all be set and seen in the preview; Export Video then asks in a centred "This Video Uses Plus" alert (Get Plus for the price, About Plus, Not Now), and the bar above it quietly lists what's being previewed. Settings that can't be previewed ask as they're changed and stay as they were (a later Day Starts At, turning the reminder on, turning on Closest to a Time, importing a custom range, which can still be set up and counted).
- **Marking:** a small `plus.circle` in the accent (`PlusMark.symbol`; not a four-pointed star) (`PlusMark`, `PlusLabel`) before each Plus setting's name, hidden once unlocked, with a footer saying what it means where it's chosen. Segmented controls show plain one-colour text only (an inline image is dropped), so Week, Month and Custom are explained in the Period footer instead. Once unlocked, Settings' Plus section starts with a thank-you line. Never mark a whole control when part of it is free: the Opening's text is free, so its Text switch isn't marked, only the footer says own words are Plus. No outlines or banners: it should never feel pushy.
- **Free defaults:** without Plus the export starts on Year with the date off (`AppSettings.defaultExportPeriod`, `defaultShowsTimestamp`), also after Reset to Defaults, so a first export never asks.
- **Buying:** Settings > Support the App > Plus (low down, above Storage) opens `PlusView`: a note from the developer (a student, working alone), what's included, the price and Restore Purchases. `PlusStore` (StoreKit 2) checks entitlements at launch and follows `Transaction.updates`; the last answer is kept in `AppSettings.plusUnlocked` so features are right before StoreKit replies. In Debug, `-plusUnlocked YES|NO` overrides it and `-openPlus YES` (with `-openSettings YES`) opens the page.
- **Subscription:** only if accounts and hosted cloud storage are added later

Users supply their own audio files. There is no licensed music library, and DRM-protected Apple Music tracks will not work.

**Main competitor:** 1 Second Everyday. The aim is to stand out through private in-app Live Photos, polish, and paying once with no watermark.

## Running

- **Simulator:** `scripts/run-sim.sh` builds, boots the simulator if needed, installs and launches. Pass a name to choose another simulator, e.g. `scripts/run-sim.sh "iPhone 17e"`. The default is iPhone 18 Pro.
- **Unit tests:** in `ClipCore/`, run `swift test --scratch-path ~/Library/Developer/Xcode/DerivedData/clipcore-swift-test`. A plain `swift test` builds into `.build/` here and fails code signing for the same iCloud reason as below.
- **Debug launch arguments** (Debug builds only) act once per launch (`DebugLaunch.once`), since views that run them reappear, e.g. `xcrun simctl launch booted <bundle id> -openDay 2026-12-27`:
  - `-openDay yyyy-MM-dd` opens that day
  - `-openExport YES` opens the export screen; add `-clipLength 2.5` to set the clip length and `-runExport YES` to start exporting straight away
  - `-openSettings YES` opens Settings; add `-settingsAtBottom YES` to scroll to Storage
  - `-openImport YES` opens the import screen; add `-autoImport week|month|year` to run Auto Import straight away, from the last source chosen (`-autoImportStart yyyy-MM-dd` for its starting day), or `-importLivePhotoTo yyyy-MM-dd` to put the library's first Live Photo on a day
  - For store screenshots: `-openCamera YES` with `-cameraStandIn <file in Documents>` (a picture instead of the feed, as the simulator has no camera), `-openMonth yyyy-MM` (the calendar or gallery on that month), `-openDay … -openDayPicker YES`, `-openSettings YES -openPlus YES -plusAtBottom YES` (the Plus page at its buy buttons), and `-noSettingsSync YES` (stops the simulator's iCloud copy replacing settings set for a shot)
  - On Viridis, pass them after `--`: `xcrun devicectl device process launch --device Viridis --terminate-existing <bundle id> -- -openDay 2027-01-01`
- **Device screenshots and files:** `xcrun devicectl device capture screenshot --device Viridis --destination shot.png`; copy app files with `xcrun devicectl device copy from --domain-type appDataContainer`.
- **A black camera may be the device, not the app.** Compare with Apple's Camera app (`com.apple.camera`) before debugging the app's camera code.
- **Logs:** capture, import and export log under subsystem `clipaday` (categories `camera`, `import`, `export`).
- **Physical device:** the test iPhone is called **Viridis**. Camera, Live Photo and rotation-lock checks are done on it. `scripts/run-sim.sh Viridis` builds, signs, installs and launches on it; the phone must be connected (cable or same Wi-Fi) and unlocked.
- Build output goes to `~/Library/Developer/Xcode/DerivedData`, not the repo: this folder is under `~/Documents`, and iCloud Drive's extended attributes make code signing fail there.

## Working on this project

- Make small, targeted changes that fit the existing code. Do not rewrite working code unless asked.
- Write clean code with meaningful comments that explain why, not what.
- Work on the current phase only, and tick off roadmap items when they are done.
- Unit test date logic, entry rules and export timing.
- Camera and Live Photo features must be tested on a real iPhone, as the simulator has no camera. Say clearly when something still needs a device test.
- Always commit your work. Make one small commit per completed piece of work, with a clear message, once the project builds and tests pass. Never leave finished work uncommitted at the end of a session.
- Only commit files related to the change. Never commit secrets. Don't push unless asked.
- End every task by printing a short changelog in the terminal: what was added, changed and fixed, the commit hashes, and anything unfinished or needing a test on a real iPhone.
- After each completed UI change, run `scripts/run-sim.sh` and confirm the app launches before committing.
