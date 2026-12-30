# Clipaday

An iPhone and iPad app for keeping one clip from every day of the year (a photo, video or Live Photo), then turning a week, month, year or any stretch of days into a single video.

## What it does

### Collecting your days
- **Capture in the app:** Live Photo (the default), video or photo, even with Live Photos turned off in the Camera app. Clips keep their sound. What you take in the app stays out of your photo library until you choose to save it.
- **Import from Photos:** one day at a time from a picker that opens on photos taken that day, a batch placed on the days they were taken, or Auto Import, which fills empty days for a week, month, year or custom range from all your photos or one album. Imported clips are kept as references to your library rather than copies, so they don't use your iCloud space twice.
- **Choosing between photos:** when a day has several, you choose which kind comes first (Live Photo, video or photo) and a time of day to prefer.
- **Day start:** late nights can count as the day before, so a 2am clip isn't put on the next day.
- **Daily reminder** at a time you pick, skipped on days that already have a clip. Tapping it opens the camera.

### Seeing your year
- **Calendar or gallery** with one clip per day, and a month wheel to flick back through the years.
- **Progress:** bars for how far through the month and year you are, next to a count of this year's or this month's clips. Incomplete Days lists the days still to fill.
- **Each day's page** plays its clip, with its own sound level, rotation, and Choose the Moment for which part of a video or Live Photo is used. Swipe across the clip to move between days.

### Making a video
- **Any period:** a week, month, year or custom range, starting on any day, with a live preview of exactly what will be exported.
- **Clip length** from 0.1 to 3 seconds, or in beats with music.
- **Shape and framing:** 16:9, 4:3, 3:2, 1:1 and their upright versions, filled or fitted over a blurred background.
- **Date on clips** in any corner, with a choice of style and font.
- **Music:** built-in songs or your own, with clips that change on the beat, fades, looping and sound levels for the music and the clips.
- **Timeline:** line up Days with the music, move the song, choose where the video ends, and play it all back. A simple mode just slides the song under the video.
- **Opening and Ending:** a freeze frame, black, or your own photo or clip, with text in a font of your choice and fades.
- **Exports that carry on:** on iOS 26 an export keeps going in the background, and one that's stopped picks up where it left off.
- **Remembered:** every export setting is saved as you go and syncs between your devices.

### Everything else
- **Save to Photos:** clips taken in the app can be saved one at a time or all at once, still as Live Photos.
- **iCloud backup and sync** across your iPhone, iPad and Mac. If two devices add a clip for the same day before syncing, the day page lets you keep one.
- **Themes:** eight colour themes, each with light and dark mode.
- **Accessibility:** larger text sizes, Reduce Motion, Increase Contrast and VoiceOver are all supported, without changing the app for anyone who doesn't use them.
- **Delete Clips** between two days, or all of them, with a warning about anything that isn't in Photos.
- **Storage** shows what the app's caches use and clears each one.

## Free and Plus

Clipaday is free, with no adverts, no account and no watermark. Capturing, importing, the calendar, saving to Photos and exporting a year are always free.

**Plus** is a one-off purchase for extras: week, month and custom exports, the date on clips, clips in time with your own songs, your own picture and words on the Opening and Ending, the daily reminder, choosing when a day starts, and more control over imports. Export extras can be tried in the preview before buying.

## How it's meant to feel

- **Native:** Apple's own components and behaviour wherever possible.
- **Private:** no account and no server of ours. Your clips stay on your device, backed up to your own iCloud if it's on. Meta is told about installs, launches, purchases and crashes, to measure our ads.
- **Safe:** nothing is lost to a swipe or a tap on Close. A page with unsaved changes or work still running asks first.
- **Gentle:** no streaks, since any day can be filled in later. Plus is offered quietly, never pushed.
- **Yours:** exporting your original media is always free, and nothing ever gets a watermark.

## Ideas for later

- A Home Screen widget
- Transitions between clips
- Tap tempo and automatic BPM detection
- A short note for each day
- "On this day" from past years
- Export quality options: 4K, or smaller for messaging
- More languages (the text already uses `String(localized:)`)
- Android and a web viewer

## Running it

- **Simulator:** `scripts/run-sim.sh`, or pass a simulator name: `scripts/run-sim.sh "iPhone 17e"`.
- **iPhone:** `scripts/run-sim.sh <device name>`, with the phone connected and unlocked.
- **Tests:** in `ClipCore/`, run `swift test --scratch-path ~/Library/Developer/Xcode/DerivedData/clipcore-swift-test`.
- **Purchases:** run from Xcode with `Products.storekit` selected under Edit Scheme > Run > Options > StoreKit Configuration.
- **Meta ads:** the App ID and Client Token go in `clipaday-Info.plist` (`FacebookAppID`, `FacebookClientToken`). While either is empty, Meta's SDK never starts.

You need Xcode 26 or later. The app runs on iOS 18 and later.

## How the code is laid out

- `ClipCore/` is a Swift package with no UI: dates, entry rules, export settings and timing, the timeline's layout, music scheduling, timestamps, import planning, reminders and the Plus rules. It's kept separate so it could be reused on other platforms, and it's where the unit tests live.
- `clipaday/Services/` holds the camera, photo library, import, export, sound, cache, sync, notification and purchase code.
- `clipaday/Views/` holds the SwiftUI screens. Colour themes are in `AppTheme.swift`.
- `clipaday/Models/` holds the SwiftData entry. Media files are kept in the app's iCloud Drive folder (or Application Support without iCloud) and referenced by relative path, never inside the database.
- `clipaday/clipaday.icon` is the app icon, made in Icon Composer.
- `pages/` is the website (home, support and privacy), published to GitHub Pages.

`CLAUDE.md` has the full spec: data rules, known pitfalls and the roadmap.
