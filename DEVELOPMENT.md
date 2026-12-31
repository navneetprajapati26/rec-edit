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
- Landing page formats section, floating platform logos, and MCP explanation with
  tools grouped into 11 categories.
- Dynamic tracks and preset templates (project schema v3, phases 1 and 2). Details at
  the end of HISTORY.
- New app icon and favicons (the wordmark's orange REC circle), and release v1.0.0
  with a macOS zip (ad-hoc signed, not notarized) and an Android APK (debug key).

Merged to `master` and released to web (December 2026): free clip dragging (extends the video,
passes other clips), the light theme surfaces, a compact Assets panel and a downloadable
MCP bridge zip (release `mcp-bridge-v1.0.0`). Details at the end of HISTORY.

Merged to `master` and released to web (30 December 2026): smooth playhead, a faster editor
with many clips, faster web export, FrameCast renamed to RECedit, and the bridge zip as release
`mcp-bridge-v1.1.0`. Details at the end of HISTORY.

Release `v1.1.0` (30 December 2026, web, Mac and Android): the phone as camera for the Mac app
and Chrome, with front and back camera, plus everything above. See the
[plan](docs/PHONE_CAMERA_PLAN.md).

Released on 30 December 2026 (PR 5): the landing page redesigned around dark-theme
screenshots of the Mac app, with a studio tour, phone camera, download and question sections.

Release `v1.1.1` (31 December 2026, web, Mac and Android): on Mac the voice no longer fades towards
the end of a clip, and MCP permissions are in six groups with the tools each one unlocks.

## Next

Open work, next phases and checks still to do are in [to-do.md](to-do.md).

## Known limits

- Phone camera in the browser: Chrome and Edge on a computer only. A reloaded page needs a
  new code; press Stop on the phone first.
- Silence removal and in/out cuts do not show on a timeline that has clips.
- Web export gives MP4 only when the browser can encode H.264 and AAC at the chosen
  size; otherwise it gives WebM. Only Chrome on a Mac has been checked.
- A web app installed from the old GitHub address must be reinstalled from
  https://recedit.xyz/app/. Browser recordings made there do not appear on the new domain.

## Last checks (31 December 2026, for v1.1.1)

`flutter analyze` clean; 303 Flutter, 52 Mac and 61 web tests passed. Android unit tests were not
run again (only the version changed there). Not checked by hand: an export with the voice fix, the
permissions dialog, the APK on a device. Details at the end of HISTORY.
