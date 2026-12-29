# Review: the export flow, Opening and Ending

Branch `feature/export-flow`, made from `feature/clip-sound-and-music`. Not pushed or merged.

## 1. Status

- **Built:** all four stages:
  - The export screen with its editors, and a separate Timeline editor.
  - The Opening.
  - The Ending and the End line.
  - Polish, VoiceOver and checks in each shape.
- **Build:** the app builds and launches on the iPhone 18 Pro simulator.
- **Tests:** the ClipCore tests pass, 165 tests in 32 suites. The brief's tests are in `BookendTests.swift`:
  - The default export matches the old result.
  - The Opening resizes with Days, disappears and comes back, and keeps the song lined up whether on or off.
  - The Ending, joined and separate, pushed shorter, hidden and restored.
  - Default text for each period, and edited text surviving a period change.
  - Fades at full length, fades that are too long, and adding or removing a BPM.
  - Beat timing within one frame with the Opening on.
- **Exports checked in the simulator** (measured with ffprobe):

  | Export | Video | Result |
  |---|---|---|
  | Default (15 clips, 1 s) | 15.000 s, 450 frames | Same as before this branch |
  | Opening, full-length fade | 19.000 s, 570 frames | Black, then fades into "December 2026", then Days |
  | Ending 2 s long, End line 5 s after Days, song at 120 BPM | 20.000 s, 600 frames | Freeze frame with text, fading out, then black. The song plays to the End line and has faded by then |
  | 9:16, both on, long text | 22.000 s, 1080×1920 | Text wraps inside the frame |

- **Simulator only:** nothing was installed on Viridis.
- **Saved data:** none was reset and no user media was deleted. Debug runs changed the simulator's remembered shape, clip length and clip sound.

## 2. Look at these first

1. **Several drags and taps haven't been tried by hand.** I couldn't drag in the simulator. I placed things with launch arguments and checked the drawing, the exports and the unit-tested rules. Try each of these:
   - The Ending's grip, including the light haptic and the End flag lighting up when it hits the End line.
   - Dragging the End flag on the ruler.
   - Days snapping to 0:00 and to beats while the Opening is on.
   - Tapping the Opening and Ending bars to open their editors.
2. **Photo or Clip backgrounds haven't been exported.** Choosing from Photos or from your days is built and wired up, but hasn't been run end to end. That includes:
   - The Sound slider for clips that have audio.
   - The fallback to the freeze frame, with a message, when media can't be read.
3. **Music no longer carries over between exports, as the brief asked.**
   - Each export starts with no song, Opening or Ending.
   - The old saved `musicSettings` is ignored, not deleted.
   - Shape, clip length and the clip sound level are remembered.
4. **The remembered clip sound level is the last one set.**
   - After a music export it's usually 20%, so the next export without music starts at 20%.
   - Reset to Defaults puts it back to 100%.
5. **Without a song, the audio track stops at the last clip's sound.** For example, a 22 s video with an Ending had 19 s of audio. Players treat the rest as silence. Padding it is a small change in `SoundMix`.
6. **Opening and Ending text is drawn with `ImageRenderer`.** Each Opening and Ending is cached under its own key (`b1`), so changing one never re-renders a day's clip. I haven't timed the rendering on a device.
7. **Very long text in 9:16 will look small.** Text shrinks to as little as 25% of its size before it's cut off.

## 3. Export flow, before and after

**Before: 2 taps for a default export.**
Home → **Export** (sheet) → **Export Video** (at the top of the form).

The form was one long scroll:
- Preview, then the Export Video button.
- Range.
- A Music row, opening Add Music: song, BPM, clip length, timeline and sound levels.
- Length of Each Clip.
- The Recommended and Other shape lists, and Framing.
- The timestamp.

**After: still 2 taps, and no editor needs opening.**
Home → **Export** → **Export Video**, which is always visible at the bottom.

The screen, top to bottom:
- A pinned preview with the total length.
- Period.
- Shape and Date on Clips.
- Music and Length of Each Clip.
- Opening and Ending, each with a switch and a summary, then Timeline.
- Reset to Defaults.

Each row opens an editor with **Done** and **Next: …**. The order is Shape → Date on Clips → Music → Opening → Ending → Timeline.

## 4. Decisions I made for you

| Decision | Where to change it |
|---|---|
| Added a **Date on Clips** row and editor beside Shape, as the brief's list had no place for the timestamp | `ExportView`, `DateEditorView` in `ExportEditors.swift` |
| Next order: Shape, Date on Clips, Music, Opening, Ending, Timeline | `ExportEditor.next` in `ExportView.swift` |
| Reset to Defaults doesn't reset the date overlay | `ExportView.resetToDefaults()` |
| Copies of songs and bookend media are cleared when Export opens, not when it closes | `ExportView.startFresh()` |
| The export screen's preview plays clip sound but not the song. The Timeline plays the real mix | `ExportPreview`, `TimelinePlayer` |
| The Timeline's picture shows a still for each clip, and the Opening or Ending card as it looks at that point in its fade | `TimelineFrame` in `TimelineEditorView.swift` |
| With Fade Music Too on and the Ending shortened, the music fade ends at the End line rather than the Ending's edge, so the song doesn't cut out during the black | `ExportComposer.compose` |
| Adding a song keeps where Days and the End line are, and starts the song at 0:00 | `MusicSettings.setSong` |
| With the Opening on, Days snap to whole beats from 0:00, and gently to 0:00 within 10 pt. Otherwise the existing snap to strong waveform peaks applies | `MusicTimelineView`, `.clips` drag |
| The End flag snaps to the end of Days, the song's end and whole beats after Days. The Ending's grip snaps to beats | `MusicTimelineView`, `.endLine` and `.endingEdge` drags |
| The End line's handle is a flag on the ruler, just after the line, so it stays apart from the playhead and the Ending's grip | `drawEndFlag` |
| Opening and Ending bars are lighter, striped and outlined, with their name or, when narrow, an icon, so they don't rely on colour | `drawBookend` |
| The Ending can't be shorter than 0.1 s | `TrackLayout.setEndingEdge` |
| Text style: bold white at 11% of the frame, a 25% dim and a shadow, 10% margins, shrinking to 25% | `BookendTitleView` in `BookendService.swift` |
| Range text for other periods uses the locale's interval format, e.g. "12–18 January 2027" | `Bookend.openingDefaults` |
| The preview is 190 pt tall, so more rows fit under it | `ExportPreview` |

## 5. iPhone test steps

1. **Default export.** Home → Export → Export Video. It takes 2 taps and should look and sound as it did before this branch.
2. **Rows.**
   - Change the shape, clip length and period. The preview follows each change.
   - Close and reopen Export. Shape and clip length are kept; music, Opening and Ending are off.
3. **Opening.**
   - Turn it on with a month period. Days move right by 4 clips, and the preview starts with the month's name over the first frame.
   - Change the period: the text follows. Edit the text, then change the period again: your text stays.
   - Try Black, then a Photo or Clip from Photos and from your days. Try a video with sound and its Sound slider.
   - Try each fade, then export and watch it.
4. **Music and Timeline.**
   - Add a song with a BPM, then open Timeline.
   - Drag Days. They snap to beats and to 0:00.
   - At 0:00 the Opening disappears, and its row says "Move Days right to show the Opening". Drag Days right again and it comes back.
   - Tap the Opening bar: its editor opens.
5. **Ending.**
   - Turn it on. It lasts 6 beats (or 3 s without a BPM) after Days and fades out.
   - In Timeline, drag the End flag right. The Ending grows with it.
   - Drag the Ending's grip left. Black appears before the End line, with the song still playing.
   - Drag the grip right into the End line. You feel a light tap and the flag lights up.
   - Move the End line back to the end of Days: the Ending hides. Move it out again: the Ending returns.
   - Export and check that the music has faded by the End line.
6. **Turn both off.** Days and the song move back by only the space the Opening added.
7. **VoiceOver.**
   - In Timeline, swipe through Playhead, Opening, Days, Ending, End Line and Song (or Add Music).
   - Swipe up and down on Ending and End Line to adjust them.
8. **Shapes.** Export once in 9:16 and once in 16:9 with long Opening text. The text stays inside the frame.
9. **A year of clips.** Check the Timeline stays smooth, and the Opening and Ending don't slow the export.

## 6. Changelog

| Commit | What |
|---|---|
| `c90134b` | Export flow: one screen of rows with editors for Shape, Date on Clips and Music, each with Done and Next. An always-visible Export bar, Reset to Defaults, and a separate Timeline editor that works without music. The clip length slider moved out of Music |
| `077743b` | Opening: background, text, fade and length rules, rendered as its own cached segment. The preview card, the Timeline and overview bars, and Days snapping. ClipCore's `Bookend` and `FadeOption` types, with tests |
| `29fd0a5` | Ending and the End line: an Ending that can be resized and joined to the End line, the End flag on the ruler, and the haptic and highlight when the Ending is blocked. VoiceOver for both |
| `313b681` | Polish: a smaller preview, a VoiceOver Add Music button, fixed debug text arguments, and checks across shapes |
| `c5645c7` | CLAUDE.md: the new names, rules and flow. Fades and title cards are no longer listed as out of scope |
| this commit | This review |

**Still needs a device test:** items 1 and 2 in section 2, and export speed with a year of clips.
