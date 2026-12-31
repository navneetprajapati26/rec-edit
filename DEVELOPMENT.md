# RECedit status

Keep this file under 60 lines: current state only. Put phase reports and longer
notes at the end of [docs/HISTORY.md](docs/HISTORY.md).

## Done

Phases 0–11, then (December 2026) web take folders, in-project sources with
per-clip framing, emptied timelines staying empty, and the three-item sidebar with
a single Settings page. All merged to `master` and released to web.

Also merged and live (December 2026):

- Landing page from `landing/` at https://recedit.xyz/, with the Flutter app at
  `/app/`. One workflow publishes both on a push to `master`.
- Web MP4 export above 720p; the H.264 level is chosen per export.
- MIT licence.
- App and landing page both use Inter. Light surfaces step up like the dark
  ones: sand page, cream panel, white card, with a 3:1 border on controls (checked by
  `test/theme_surface_test.dart`). The app page is darker than the landing page's cream.
  Use `colorScheme.legible(color)` for colored text and icons. Empty states
  show the logo.
- Landing page with formats, a studio tour and the MCP tools in 11 categories.
- Dynamic tracks and preset templates (project schema v3, phases 1 and 2).
- App icon and favicons (the wordmark's orange REC circle).

Also released to web in December 2026: free clip dragging, light theme surfaces, a compact Assets
panel, smooth playhead, faster editing and web export, the rename to RECedit, and the bridge zip
(release `mcp-bridge-v1.1.0`). Details at the end of HISTORY.

Release `v1.1.0` (30 December 2026, web, Mac and Android): the phone as camera for the Mac app
and Chrome, with front and back camera, plus everything above. See the
[plan](docs/PHONE_CAMERA_PLAN.md).

Release `v1.1.1` (31 December 2026, web, Mac and Android): on Mac the voice no longer fades towards
the end of a clip, and MCP permissions are in six groups with the tools each one unlocks.

Release `v1.2.0` (31 December 2026, web, Mac and Android): MCP tools work on clips,
saved permissions without extra questions, complete long transcripts, import and export folders, voice
clips, audio files and export loudness. Details at the end of HISTORY.

## Next

Open work, next phases and checks still to do are in [to-do.md](to-do.md).

## Known limits

- Phone camera in the browser: Chrome and Edge on a computer only. A reloaded page needs a
  new code; press Stop on the phone first.
- Removing silence listens to one sound, mainly the microphone. A cut can remove time where a voice
  clip or music plays, so check the proposal first.
- Voice clips and the approved import and export folders are Mac only.
- Web export gives MP4 only when the browser can encode H.264 and AAC at the chosen
  size; otherwise it gives WebM. Only Chrome on a Mac has been checked.
- A web app installed from the old GitHub address must be reinstalled from
  https://recedit.xyz/app/. Browser recordings made there do not appear on the new domain.

## Last checks (31 December 2026, v1.2.0)

`flutter analyze` clean; 376 Flutter, 70 Mac (1 skipped) and 74 web tests, the bridge test and the
Android unit tests passed; web app and landing page build. The MCP changes were tried in a
separate copy of the Mac app with a scripted client; what is left is in to-do.
