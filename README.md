# Clip a Day

An iPhone app for keeping one clip from every day of the year (a photo, video or Live Photo), then turning a week, month, year or any range into a single video.

The name isn't final.

## What it does

- **Capture** a Live Photo or video in the app, even if Live Photos are off in the Camera app. In-app clips stay out of your camera roll until you choose to save them.
- **Import** from your library: one day at a time, a batch placed on the days they were taken, or Auto Import, which fills empty days for you.
- **Calendar** with one clip per day. Swipe between months and between days. Clips loop as you look at them.
- **Export** any range as one video. You choose how long each clip lasts, the shape (16:9, 4:3, 9:16 and others) and whether to fit or fill.
- **Daily reminder** at a time you pick. It's skipped on days that already have a clip, and tapping it opens the camera.
- **Day start:** late nights count as the day before if you want, so a 2am clip isn't the next day.

## How it's meant to feel

- Native, using Apple's own components wherever possible.
- Private: there's no account and no server. Everything stays on your phone.
- Exporting your original media is always free, and nothing ever gets a watermark.

## Where it's up to

Phase 0 (capture, import, calendar, reminder) and Phase 1 (exporting, saving to Photos, video, replace and delete, import) are built. Music for exports comes next. Nothing counts as done until it has been tested on a real iPhone.

iCloud backup and sync is built: entries sync through CloudKit, and photos and videos are kept in the app's iCloud Drive folder, so they survive deleting the app. It works on iPhone and iPad.

Coming later: widgets and streaks, then the App Store with a one-off unlock.

## Running it

- **Simulator:** `scripts/run-sim.sh`, or pass a simulator name: `scripts/run-sim.sh "iPhone 17e"`.
- **iPhone:** `scripts/run-sim.sh Viridis`, with the phone connected and unlocked. Replace `Viridis` with your own device's name.
- **Tests:** in `ClipCore/`, run `swift test --scratch-path ~/Library/Developer/Xcode/DerivedData/clipcore-swift-test`.

You need Xcode with the iOS 18 SDK or later. The app targets iOS 18.

## How the code is laid out

- `ClipCore/` is a Swift package with no UI: dates, entry rules, export settings and import planning. It's kept separate so it could be reused on other platforms.
- `clipaday/Services/` holds camera, photo library, import, export and notifications code.
- `clipaday/Views/` holds the SwiftUI screens.
- `clipaday/Models/` holds the SwiftData entry. Media files are stored in Application Support and referenced by relative path, never inside the database.

`CLAUDE.md` has the full spec: data rules, known pitfalls and the roadmap.
