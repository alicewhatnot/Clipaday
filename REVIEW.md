# Review: clip sound and Add Music

Branch `feature/clip-sound-and-music`, four commits on top of `main`. Not pushed or merged.

## 1. Status

- **Built:** all of stage 0 (clip sound), stages 2–4 (song, BPM, clip length) and stages 5–7 (timeline, lining up, shorter songs).
- **Partly done:**
  - The export screen's own preview plays clip sound at the right levels but not the music. The timeline on the music screen is the preview with music.
  - The timeline preview reads clip sound straight from the originals, so it doesn't have the export's 10 ms fades at cuts.
- **Not started:** nothing from the brief. Built-in songs were left out as asked, with `Song.knownBPM` ready for them.
- **Build and tests:** the app builds and launches. The ClipCore tests pass: 141 tests in 27 suites.
- **Simulator only:** checked on the iPhone 18 Pro simulator with the 15 test entries and a generated 120 BPM test song. Nothing was installed on Viridis.
- **Saved data:** no saved data was reset. Debug runs did change the simulator's music settings and export clip length.

## 2. Look at these first

1. **Microphone and Live Photo sound haven't been tested.** The simulator has no camera. The microphone is added only when access is allowed. After adding it, Live Photo capture is switched back on, because adding an input can turn it off. If Live Photos fail after granting the microphone, start here: `LivePhotoCaptureService.addMicrophoneIfNeeded`.
2. **New permission prompt.** The camera now asks for the microphone straight after the camera prompt, the first time it opens. If access is denied, clips record silently.
3. **Live Photos with sound play differently on their day page.** `PHLivePhotoView` can't set a volume, so they now loop their paired movie in an `AVPlayer`. They lose the system Live Photo playback style. Live Photos without sound still use `PHLivePhotoView`.
4. **Performance with a year of clips hasn't been tried in the app.** Only 15 clips were available. The cut timing is unit-tested across 365 clips. The timeline draws only what's on screen. Two things could still be slow:
   - Rebuilding the preview's sound after each drag, with 365 inserts.
   - The music screen redrawing 30 times a second while playing.
5. **Every existing export segment will re-render once.** The cache key went from v3 to v4 so old segments without sound are rebuilt.
6. **Clip length is now remembered** between visits to Export, using the new `exportClipLength` key. Before, it went back to 1.0 s each time. Both sliders need one shared, saved value, so this was the simplest way.
7. **`ExportSettings.clipLength` no longer rounds to a tenth.** Beat lengths must stay exact. The sliders do the snapping instead, through `ClipLengthScale`.
8. **Clips that are only in iCloud** are silent in the timeline preview until their file is on the device. The export downloads them first, as before.
9. **Peak snapping uses a guessed threshold:** a peak must be at least 60% of the song's loudest moment and 1.5× the moment before it. With my test song it didn't snap. Its clicks are barely louder than its base tone, so a real song needs trying. `Waveform.strongPeak` is in ClipCore.
10. **Commits sometimes time out** because the repo is in iCloud Drive. One retry was needed. Check `git status` if a commit looks missing.

## 3. Decisions I made for you

- **Silent switch:** a day's clip plays through the ambient audio session, which mixes with other audio and follows the silent switch. Pressing Play on the timeline uses the playback session, which ignores the switch. To change it, see `AudioSessionService`.
- **BPM search engine:** DuckDuckGo, chosen for privacy. Change it in `AddMusicView.searchURL`.
- **Songs are stored on this device only,** in Application Support/Music. They aren't synced or backed up like clips, because they're the user's own files. To change it, see `MusicLibrary.folder()`.
- **Replacing or removing a song:**
  - A new song clears the BPM and moves both tracks back to 0:00.
  - The clip sound level only drops to 20% when music is first added. Replacing a song keeps the level you chose.
  - Removing the song resets the clip sound level to 100%.
  - This is in `MusicSettings.setSong` and `removeSong`.
- **BPM is applied when you leave the field** (Done or tapping away), not on every keystroke. Otherwise typing "127.5" would snap the clip length at "1", "12" and "127".
- **Sound control layout:** the mute button is always shown. The slider replaces the word "Muted" when unmuted. It stays on screen while you drag it to zero, so the gesture isn't cut off.
- **±0.01 s at 0:00:** moving the clips earlier when they already start at 0:00 moves the song later instead, which lines them up the same way.
- **How far the song can be dragged:** it always keeps at least half a second overlapping the video, so it can be dragged back.
- **Zoom limits:** zoomed in fully, 1.5 s fills the screen. The zoom buttons change the zoom by 1.25× per step. After "Start Clips Here", it zooms to 3 s around the start.
- **The timeline is pinned above the form,** like the export preview, so its drags never fight the form's scrolling.

## 4. Test on your iPhone

1. **Video sound.** Open the camera and allow the microphone when asked. Record a video while talking. On the day page, a speaker button and slider sit between the clip and "Taken in the app", and you hear yourself.
2. **Live Photo sound.** Take a Live Photo while talking. Its day page has the same control and plays with sound, with the LIVE badge still shown. Save it to Photos: Photos should still show it as a Live Photo, with sound.
3. **Photo mode.** Take a plain photo. There's no sound control.
4. **Microphone denied.** In iOS Settings, turn the microphone off for the app. Take a video and a Live Photo: both work, have no sound control, and export silently.
5. **Existing entries.** Open days filled before this update, both imported and in-app. They open and play as before. Clips with sound now show the control, set to unmuted at 100%.
6. **Volume.** Drag the slider down: the sound gets quieter straight away. Drag it to zero: it mutes. Tap unmute: it comes back at the volume from before you dragged. Close and reopen the day: the setting is kept.
7. **Silence elsewhere.** Thumbnails and the calendar stay silent. Turn on the silent switch: a day's clip goes quiet.
8. **Export sound.** Export a week with sound clips, photos and one clip muted on its day. Each clip's sound is cut to match its picture, there are no clicks at cuts, photos are silent, and the muted clip stays silent.
9. **Adding a song.** Export > Music > Add Your Own Song, and choose an MP3 or M4A from Files. Its title and artist show. A copy-protected file gives a clear message.
10. **BPM.** Enter a BPM: 127.5, or 127,5 if your phone uses commas. The clip length moves to whole beats, such as "2 beats · 0.94s", with a short note saying so. Go back to Export: its slider shows and steps the same way. Enter 400: you're told it must be 20–300. Clear the field: the length rounds to a tenth.
11. **BPM help.** Tap "?" and then "Look up this song's BPM". A browser opens inside the app, searching for the song.
12. **Timeline playback.** Press play: you hear the song with the clips at 20%, the picture changes with each clip, and the playhead is followed. Scroll away: following stops. Press play again: it resumes.
13. **Start Clips Here.** Press it on a beat while playing: the clips jump to that moment and playback carries on. When you stop, it zooms in on the start. Use ±0.01 s to fine-tune. If it snaps to a beat, you feel a light tap.
14. **Dragging the song.** Drag it left past 0:00: its start is cut off and shows faintly to the left. Drag it right: it starts later, with "No music" shaded before it.
15. **Zoom.** Hold the zoom buttons: the zoom keeps changing. Pinch to zoom around your fingers. Double-tap the overview bar to see the whole video.
16. **Overview bar.** Drag its highlight, or tap the bar to jump there.
17. **Shorter song.** With a song shorter than the video, a note says when the music ends, and the part after it is shaded.
18. **Export with music.** Export again. The export matches the preview's sound and timing, the black before the clips if they were moved later, and its length.
19. **VoiceOver.** The playhead, clips, song and overview can be adjusted by swiping up and down. The buttons and sliders are read out by name.

## 5. Changelog

**Added**
- Clip sound: microphone in capture; `hasAudio`, `isSoundMuted` and `soundVolume` on entries; a scan for existing entries; the day page sound control; sound in exports, mixed by `SoundMix` (`846fd9a`).
- Frame-exact cut timing (`ClipTimeline`), black before late-starting clips, and per-clip sound cached at full volume with 10 ms fades (`846fd9a`).
- The Add Music screen: song import with title and artist, replace and remove, copy-protection and unreadable-file messages, optional BPM with help and web lookup, and one clip length shared by both sliders that snaps to beats (`69812d5`).
- The music timeline: tracks, waveform, ruler, overview, zoom, playback of the exact mix, Start Clips Here, peak snapping, ±0.01 s buttons, Clip Sound level, the shorter-song note, and VoiceOver (`1532e15`).
- ClipCore: `SoundLevel`, `ClipTimeline`, `Song`, `MusicSettings`, `Tempo`, `ClipLengthScale`, `TrackLayout`, `TimelineViewport`, `RulerScale` and `Waveform`, with tests.
- Debug launch arguments: `-exportStart`, `-importSong`, `-songBPM`, `-openMusic`, `-musicPlay`, `-musicStartClipsAfter`, `-musicZoom`, `-songOffset`.

**Changed**
- Segment cache key v3 → v4, keyed by frame count instead of clip length.
- Export clip length is remembered.
- The export preview plays clip sound.
- CLAUDE.md: clip sound and music rules, the roadmap, and a Future ideas list.

**Fixed**
- Joining sound into a composition failed with error -12780 when the source `AVURLAsset` was released too early. Assets are now kept alive until their track is inserted (`846fd9a`).
