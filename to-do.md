# To do

Changes that must come first go in [IMPORTANT_TODO.md](IMPORTANT_TODO.md); it is empty now.

Everything that is left after release 1.2.0 (31 December 2026). Pick one item at a time. When it
is done, remove it here and add the details to the end of [docs/HISTORY.md](docs/HISTORY.md).

## Next phases

1. **Phone camera, phase 4: full quality.** The phone also records its own 1080p file and copies
   it to the laptop after the take. See [the plan](docs/PHONE_CAMERA_PLAN.md).
2. **Timeline, phase 3: the rest of clip dragging.** See
   [TIMELINE_PROMPT.md](docs/TIMELINE_PROMPT.md).
3. **Timeline, phase 4: precision.** Sync lock, ripple, roll, slip, marquee, copy and paste.

## Bugs and small improvements

- Editor: after an export the Export button stays greyed and the status bar says "Export 0%" until
  something else redraws the screen. `export()` in `editor_screen.dart` clears `externalBusy` without
  `e.refresh()`. The same code is on `master`.
- Export dialog (Mac): the source rate reads "30.000001907348633 fps".

- Web: the export dialog says "Choose location in macOS Save panel" and "Reveal in Finder".
- Web: the editor's status bar says "MCP  off" while the bridge is paired. (Both are on `master` too.)

- Media setup: when a permission request fails, for example closing the screen picker, all device
  lists become empty until **Refresh devices**. Keep the last lists instead.
- Mac: the first picture of a recording is black. A fix is ready on the local branch
  `claude/dazzling-faraday-d906b2` (commit `8e0755c`); it needs a check with a real recording, then
  a merge. It touches the same lines of `VideoWriter.swift` as the phone camera.
- Phone camera in the browser: reloading the page leaves the phone waiting for two minutes. Say
  goodbye to the phone when the page closes.
- Add a button to restore a removed recording to a project.
- A Mac project emptied before the `sourcesAdopted` marker existed opens showing its recording.
- Mac preview: a video clip followed by a longer image or placeholder probably stops where the video
  ends (found by reading the code, not tried).
- Removing silence should also look at voice clips, not only the main sound.
- Voice clips and approved folders exist only on Mac. Web and Android say so.
- A setting changed while the library reloads can be replaced by the older loaded value, and the next
  save then writes the older one. This includes the saved MCP permissions.
- A project authorized for MCP before the preferences have loaded is saved only with the next change
  of access.
- Rewrite `TESTING.md`; it describes phase 8.

## Release and accounts

- Release the MCP bridge zip again: it now shows the real tool descriptions and waits longer.
- Sign and notarize the Mac app (needs a paid Apple Developer account), so it opens without
  **Open Anyway**.
- Mac release build: leave out the `get-task-allow` entitlement, which lets a debugger attach.
- Sign the Android app with a release key instead of the debug key of one computer. Existing users
  must then reinstall, which deletes their recordings on the phone, so do it early.
- Android 17: when Flutter moves to target API 37, add and ask for `ACCESS_LOCAL_NETWORK`.
- Delete the old `rec-edit-webpage` repository.
- Custom domain. Browser recordings do not follow to a new domain, so users must export first.

## Check by hand

After the feature folders and Riverpod change (branch `refactor/feature-layers`), on the Mac: record
screen and camera and watch the microphone meter, pair a phone, change the theme, edit and export, and
answer an MCP question. Run the Mac tests with the RECedit app closed.

Phone camera:

- Lips against voice with a clap, at the start and end of a 10-minute recording (Mac and Chrome).
- Chrome with the phone as hotspot, and with a real shared screen and microphone.
- The live web app, Edge, Windows, a home router and guest Wi-Fi.
- Camera switching and the complete ending of a recording in the Mac app.
- Turning the phone, a second phone scanning a used code, an incoming call, low battery, the
  notification's Stop button.

Everything else:

- The redesigned landing page on the live site: Safari, a real phone, WhatsApp and LinkedIn previews, and the Mac and Android
  downloads. Raise `release` in `landing/app/site.mjs` with every new version.
- Free clip dragging in the Mac app and by touch.
- Smooth playhead on web and Android, at 0.5× and 2×, and on real recordings.
- A recording and 1080p export in the live web app.
- The first start after the rename, on Android with existing projects.
- Mac app: tracks and presets, the sources, emptied-timeline and Settings changes.
- Recording with camera and screen on Mac, web and Android.
- Mac app: the voice stays equally loud to the end, in playback and in an exported MP4.
- The new MCP permissions dialog in the Mac app and on web, with a connected AI app.
- MCP in v1.2.0 (a scripted client in the Mac app passed, see HISTORY):
  - "Allow all", then start a recording without a question from RECedit (macOS may still ask once).
  - Transcribe a real recording, longer than two minutes, in English and in Hindi (computer voices only so far).
  - Choose the import and export folders with the macOS window (the trial skipped it), restart, and use
    them. Then disconnect the drive.
  - Listen to voice clips and music in the preview and the MP4.
  - Create voice and the export window, by hand.
  - An export with "Even out loudness", by ear, and in Safari or Firefox.
- A real AI app connected with the setup snippets in Settings → MCP integration.
- The MCP bridge zip on Windows and Linux, and pairing from the public site.

## Ideas for later

- Phone camera: zoom and torch from the laptop, battery and heat warnings, USB tethering, phone
  sound.
