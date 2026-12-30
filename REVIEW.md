# Review: bug fixes from the Viridis test

All work is on `main`, one commit per fix, not pushed. ClipCore has 216 tests, all passing, and the app builds and launches in the iPhone 18 Pro simulator. All testing was in the simulator; nothing was installed on Viridis, and no user media or saved data was deleted.

## The fixes

| # | Fix | Status | Root cause | Commit |
|---|---|---|---|---|
| 1 | Sound on Live Photos and videos | Fixed; needs an iPhone check | `MediaInspector.hasAudio` gave `false` when it couldn't read a file. At launch the audio scan runs while `prepareCloud()` moves files into iCloud, so a clip could be marked silent permanently: it played muted and its sound controls disappeared. Exports also mixed every audio track, so iPhone videos played their disabled spatial-audio copy as well, doubling the sound. Autoplay uses `.ambient`, so the silent switch mutes it. | 65afc84 |
| 2 | Fit/Fill | Fixed | The export was already right: a 16:9 clip in 4:3 Fit measured 1440×810 with 135 px blurred bands above and below. The preview was wrong. It drew every clip in one reused `AVPlayerLayer` and left the shape to the layer's own aspect handling, so each newly shown clip was drawn stretched across the frame. | 5fbaa06 |
| 3 | Swiping the calendar opens a day | Fixed; needs an iPhone check | The month grid isn't a scroll view: it's plain buttons under a custom swipe gesture. A button only cancels when the finger leaves it by a wide margin, so a swipe that ended on the grid opened the day under the finger. | 0540dc0 |
| 4 | Changing the volume changes the day | Fixed; needs an iPhone check | `DayPager` put the day swipe on the whole page, so dragging the volume slider sideways also changed the day. | e1c23eb |
| 5 | Remember all export settings | Fixed | This was by design: after an export, Export dropped the song, tempo and timeline positions (`keptAfterExport`) and reset the period's days. A missing song file also cleared the whole music setup without saying so. | 7ae81e8 |
| 6 | Reset to Defaults resets the font and everything else | Fixed | Reset rebuilt the music settings, so the Opening's and Ending's fonts did reset. But it never touched the Date on Clips settings, which are stored separately: their font, style, position, month and year all survived a reset, as did Use for All Text. | 9fcd847 |
| 7 | Loop music option and warnings | Fixed | The notes compared the song's end with the End line rather than with the end of the clips and Ending. So a song that covered every clip and the Ending still got a warning when the End line was later. The loop switch was never greyed out, and a song longer than the video could still loop. | 5bab6cf |
| 8 | Hint above Start at Playhead | Fixed | A caption ("Start Days on a strong beat…") sat between the overview bar and Start at Playhead in the Advanced timeline. | bb914bf |
| 9 | Opening zoom in the Advanced timeline | Fixed | The editor always opened fitted to the whole project, so a week in a long project was a sliver. The view also couldn't start before the project's start, so Days at 0:00 could never be centred. | 94a87e9 |
| 10 | Auto Import starting day (added mid-task) | Fixed | Auto Import only offered the current week, month or year so far (`ExportRange.soFar`), with no way to pick an earlier one except Custom. | 9ebac8b |

Two more commits come before the fixes: 7f769cc (Xcode removed comments from `clipaday-Info.plist`, committed on its own as asked) and 3037ca4 (roadmap items that passed on Viridis are ticked).

## Look at these first

1. **Sound (fix 1) needs the phone.** The cause I found is a file-read race that sets `hasAudio` to false for good. A one-time recheck now resets that flag for every clip that has a sound file, so clips silenced earlier get their sound back on the next launch. I couldn't test the microphone in the simulator. If a new recording on Viridis still has no sound, the capture path is next to check. The code looked right: the mic is added, and Live Photo capture is turned back on afterwards.
2. **Calendar swipes (fix 3).** Any touch that moves more than 10 points is now a swipe and never opens a day. A tap within 0.35 s of the month changing is ignored. Both limits are guesses for a real finger, so check they feel right on the phone.
3. **Loop greyed out (fix 7).** While the song lasts the whole video, the switch shows off even if looping was on. The choice is kept and comes back if the video grows past the song. A song that ends in the black after the Ending gets no warning.
4. **Timeline overscroll (fix 9).** Zoomed in, the Advanced timeline can now scroll up to half a screen past either end, so Days at 0:00 can be centred. When everything is shown, it can't. This changes scrolling everywhere in that view, not only the opening view.
5. **Export now keeps the song after exporting (fix 5).** This reverses the earlier "start fresh after exporting" rule, as the brief asked. If someone expects a clean slate, Reset to Defaults gives one.

## Decisions made

- **Fix 1:** an unreadable file now gives "unknown", which is checked again later, rather than false. A clip's sound is its first enabled audio track. Touching the sound control (unmute or a slider drag) switches to `.playback`, so the user hears the clip with the silent switch on, while autoplay stays `.ambient`. A clip with no audio track says "No sound was recorded with this clip".
- **Fix 2:** one placement rule (`Framing.placement`) is shared by the renderer and the preview. Each clip in the preview gets its own player layer, framed from its poster's shape. The segment cache key moves to `v5` and the sound cache key to `a2`, so old renders are rebuilt once.
- **Fix 3:** the logic is in ClipCore (`TapIntent`) with unit tests: a 10 pt movement limit and a 0.35 s settle time after the month changes.
- **Fix 4:** only a swipe that starts on the clip, or on an empty day's placeholder, changes the day.
- **Fix 5:** everything is saved as it changes. If a song or picture file is missing, only that item is dropped, and a "Some Files Are Missing" alert names it. The Simple/Advanced preference isn't an export setting, so Reset leaves it alone.
- **Fix 6:** Reset now also restores Date on Clips (shown, month, year, position, style and font) and turns off Use for All Text.
- **Fix 7:** the rule is in `TrackLayout.loopNeed` (not needed / optional / needed), and every note and alert reads it. The content end is the end of the Ending, or of Days when the Ending is off or hidden. The warning's second wording now says "before the Ending finishes at…", because a song that only ends after the Ending no longer warns.
- **Fix 8:** the hint under the export screen's Timeline row stays.
- **Fix 9:** Days fill exactly 30% of the width when they'd be smaller fitted, never closer than the 1.5 s minimum zoom. The overview's highlight is the part of the project on screen, so it stops at the bar's edge when the view shows empty space.
- **Fix 10:** Auto Import reuses Export's starting-day range (a whole period from the chosen day, never past today). It defaults to the first day of the current period, and changing Week, Month or Year resets the day. The starting day isn't remembered between visits, as the Import screen didn't remember its period before either.

## iPhone test steps (Viridis)

1. **New Live Photo:** with the microphone allowed, take a Live Photo while talking. On its day page, tap unmute: you should hear yourself, with the silent switch on and off. Drag the volume slider and check it changes the level and doesn't change the day.
2. **New video:** record a few seconds of video while talking, then check the same on its day page.
3. **Sound in an export:** export the week containing both clips with no song. Play it in Photos and check each clip is heard once, not doubled, at about the volume set. Then add a song and check the clips are heard under it (Sound Levels for Clips defaults to 20%).
4. **Older clips:** open a day whose clip had lost its sound and its controls before this update. The controls should be back.
5. **Calendar swipes at different speeds:**
   - Swipe slowly, at normal speed and fast, starting on a day each time.
   - Try short swipes of about 2 cm.
   - Swipe and then lift your finger on a different day.

   The month should change and no day should open. Then tap a day straight after the month settles: it should open (allow about a third of a second). Check that a single tap still opens a day at once.
6. **Day swipes:** on a day page, swipe on the clip to change day. Swipe on the sound controls, the info rows and the buttons: the day shouldn't change.
7. **Fit:** set Shape to 4:3 Fit. In the export preview, a wide video should have blurred bands above and below, and a portrait Live Photo blurred bands at the sides, with neither stretched. Export and check the video looks the same.
8. **Remembered settings:** set up a song, BPM, End line, shape, date font and a custom start day. Export, close the app fully and reopen Export: everything should be as you left it. Then press Reset to Defaults: the date font should be System, the date bottom left, and the period last month.
9. **Loop music:**
   - Pick a long song: Loop Music should be greyed out with "Music doesn't need looping…".
   - Drag the End line well past the song's end: looping should be available, with no warning.
   - Move Days so the song ends before the clips do: the "Music ends at…" note and the Export alert should appear, and go away when Loop Music is on.
10. **Timeline:** open the Advanced timeline for a week. Days should be centred and fill about a third of the width, with the overview's box matching what's shown. Double-tap the overview to see everything. There should be no hint between the overview and Start at Playhead.
11. **Auto Import:** open Import. Week, Month and Year should each start on the first day of the current period. Pick an earlier Starting day and check the summary counts a whole period from it.

## Changelog

**Added**
- A "No sound was recorded with this clip" label on the day page.
- A one-time recheck that gives clips wrongly marked silent their sound back.
- The opening view in the Advanced timeline: Days centred, filling at least 30% of the width.
- A Starting day for Auto Import's week, month and year.
- A "Some Files Are Missing" alert when a saved song or picture has gone.
- Debug flags: `-resetExport YES` and `-exportPreviewLarge YES`.

**Changed**
- Every export setting is kept after exporting, until Reset to Defaults.
- Reset to Defaults also resets Date on Clips and Use for All Text.
- Loop Music is greyed out when the song lasts the whole video. Music warnings measure against the end of the clips and the Ending, not the End line.
- Only a swipe on the clip changes the day.
- The Advanced timeline can scroll half a screen past either end when zoomed in.
- The caption above Start at Playhead is removed.

**Fixed**
- Clips losing their sound for good after a file-read error.
- Doubled sound from iPhone videos' spatial-audio track.
- Clip sound being silent with the silent switch on after unmuting or dragging the volume.
- Stretched clips in the Fit and Fill preview.
- A calendar swipe opening a day.
- Dragging the volume changing the day.

**Commits:** 7f769cc, 3037ca4, 65afc84, 5fbaa06, 0540dc0, e1c23eb, 7ae81e8, 9fcd847, 5bab6cf, bb914bf, 94a87e9, 9ebac8b.

**Still open**
- iPhone checks for fixes 1, 3 and 4, plus the steps above.
- In the simulator, the export preview shows HDR video blown out. The export converts it to SDR correctly.
- Exports already continue briefly in the background (`BackgroundWork`); exports that fully survive leaving the app are still on the roadmap.

## Added after the review

| What | Status | Commit |
|---|---|---|
| Choose the Moment on the day page | Built; needs an iPhone check | 29a6aaf |
| A day's clip plays its sound straight away | Fixed; needs an iPhone check (the simulator has no silent switch) | 8bc05b1 |
| Day page note: changes here are used in exports | Done | 2f78a33 |

- **Choose the Moment:**
  - A switch on a video or Live Photo's day page shows the clip as a line from 0:00 to its end, with a small playhead starting at 0:00. The shaded part after the playhead is what's used at the current clip length.
  - Exports, the preview, the Timeline, clip sound and freeze-frame Openings and Endings all start there.
  - Decisions:
    - The playhead stops where a whole clip length still fits before the end.
    - A clip no longer than the clip length is used whole, and the page says so.
    - Cache keys change only for clips with a moment, so nothing else re-renders.
    - While it's on, a Live Photo plays its movie in a player, so dragging shows the frame.
- **Autoplay sound:** the root cause was the `.ambient` session, which the silent switch mutes. Touching the volume switched to `.playback`, which is why sound only came after moving the slider. Day clips now use `.playback` with `.mixWithOthers`, so they're heard with the switch on without stopping other music.

**Test on Viridis**
1. With the silent switch on, open a day with a sound clip: the sound should play without touching anything. Start some music first: it should keep playing alongside.
2. On a 3 s video with a 1 s clip length, turn on Choose the Moment and drag the playhead: the clip should follow the playhead. Export that week and check the clip starts at the chosen moment, with its sound matching.
3. Do the same on a Live Photo.
4. Replace that day's clip: Choose the Moment should be off again.
