# RECedit status

Keep this file under 60 lines: current state only. Put phase reports and longer
notes at the end of [docs/HISTORY.md](docs/HISTORY.md).

## Done

Phases 0–11, then (December 2026) web take folders, in-project sources with
per-clip framing, emptied timelines staying empty, and the three-item sidebar with
a single Settings page. All merged to `master` and released to web.

Also merged and live (December 2026):

- Landing page from `landing/` at `/rec-edit/`, with the Flutter app at
  `/rec-edit/app/`. One workflow publishes both on a push to `master`.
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
`mcp-bridge-v1.1.0`. Release `v1.0.0` (Mac and Android downloads) does not have these yet.
Details at the end of HISTORY.

## Next

- Make silence removal and in/out cuts change the clips (see Known limits), then
  phase 3 of [docs/TIMELINE_PROMPT.md](docs/TIMELINE_PROMPT.md): the rest of clip dragging.
- Delete the old `rec-edit-webpage` repository.
- A custom domain comes later. Browser recordings do not follow to a new domain,
  so users must export them first.

## Not verified by hand

- Free clip dragging in the Mac app and by touch.
- Smooth playhead on web and Android, at 0.5× and 2×, and on real recordings.
- A recording and 1080p export in the live web app.
- The first start after the rename, on Android with existing projects (Mac: checked).
- Mac app: tracks and presets, the sources, emptied-timeline and Settings changes.
- Real devices: recording with camera and screen on Mac, web and Android.
- A real AI app connected with the setup snippets in Settings → MCP integration.
- The MCP bridge zip on Windows and Linux, and pairing from the public https site.

## Known limits

- Silence removal and in/out cuts do not show on a timeline that has clips.
- A Mac project emptied before the `sourcesAdopted` marker existed opens showing
  its recording until it is emptied again.
- There is no button to restore a removed recording to a project.
- Web export gives MP4 only when the browser can encode H.264 and AAC at the chosen
  size; otherwise it gives WebM. Only Chrome on a Mac has been checked.
- An app installed from `/rec-edit/` opens the landing page;
  reinstall it from `/rec-edit/app/`.
- `TESTING.md` describes Phase 8 and its test counts are old.

## Last checks (December 2026)

Live site: both deploys passed, the landing page and app load without failed
requests, and Start recording opens the app. Real Chrome exports from 720p to 4K
played with sound.
Tracks (merged, deploy passed): `flutter analyze` clean, 251 Flutter, 47 web and 38 Mac tests passed,
and checked in a real browser. The Mac app was not run by hand.
