# Clip a Day

An iPhone app for keeping one clip from every day of the year (a photo, video or Live Photo), then turning a week, month, year or any range into a single video.

The name isn't final.

## What it does

- **Capture** a Live Photo or video in the app, even if Live Photos are off in the Camera app. In-app clips stay out of your camera roll until you choose to save them. Clips are silent.
- **Import** from your library: one day at a time from a picker that opens on photos taken that day, a batch placed on the days they were taken, or Auto Import, which fills empty days for you.
- **Calendar or gallery** with one clip per day, and a month wheel to flick back through the years. Bars show how far through the month and year you are, next to a count of this year's or this month's clips. Clips loop as you look at them, and each can be rotated.
- **Export** any range as one video, with a live preview. You choose how long each clip lasts (0.1 to 3 seconds), the shape (16:9, 4:3, 9:16 and others), fit or fill, and an optional date stamp.
- **Themes:** eight colour themes in Settings, each working in light and dark mode.
- **Daily reminder** at a time you pick. It's skipped on days that already have a clip, and tapping it opens the camera.
- **Save to Photos:** in-app clips can be saved to your camera roll one at a time or all at once, still as Live Photos.
- **Filming preference:** the first launch asks "How do you usually film?" (horizontal or vertical). The camera shows a small hint when the phone is held the other way, and exports default to a matching shape.
- **Incomplete Days** lists the days without a clip so you can fill them.
- **Two devices, one day:** if two devices add a clip for the same day before syncing, the day page lets you keep one.
- **Day start:** late nights count as the day before if you want, so a 2am clip isn't the next day.

## How it's meant to feel

- Native, using Apple's own components wherever possible.
- Private: there's no account and no server of ours. Your clips stay on your phone, backed up to your own iCloud if it's on.
- Exporting your original media is always free, and nothing ever gets a watermark.

## Where it's up to

Phase 0 (capture, import, calendar, reminder) and Phase 1 (exporting, saving to Photos, video, replace and delete, import) are built. From Phase 2, iCloud backup and sync, the iPad layout and skipping the reminder on finished days are built too. Nothing counts as done until it has been tested on a real iPhone, and most of it still needs that test.

iCloud keeps entries in sync through CloudKit, and photos and videos in the app's iCloud Drive folder, so they survive deleting the app.

The App Store version will be free, with Plus, a one-off purchase for extras such as week and month exports, the date on clips and a daily reminder. Exporting a year, and your original media, is always free, with no watermark.

## Running it

- **Simulator:** `scripts/run-sim.sh`, or pass a simulator name: `scripts/run-sim.sh "iPhone 17e"`.
- **iPhone:** `scripts/run-sim.sh Viridis`, with the phone connected and unlocked. Replace `Viridis` with your own device's name.
- **Tests:** in `ClipCore/`, run `swift test --scratch-path ~/Library/Developer/Xcode/DerivedData/clipcore-swift-test`.

You need Xcode with the iOS 18 SDK or later. The app targets iOS 18.

## How the code is laid out

- `ClipCore/` is a Swift package with no UI: dates, entry rules, export settings and timing, timestamps, import planning and reminder scheduling. It's kept separate so it could be reused on other platforms.
- `clipaday/Services/` holds camera, photo library, import, export and notifications code.
- `clipaday/Views/` holds the SwiftUI screens.
- `clipaday/Models/` holds the SwiftData entry. Media files are kept in the app's iCloud Drive folder (or Application Support without iCloud) and referenced by relative path, never inside the database.
- Colour themes are in `clipaday/Views/AppTheme.swift`.

`CLAUDE.md` has the full spec: data rules, known pitfalls and the roadmap.
