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
- App and landing page both use Inter. Light theme backgrounds use the landing
  page's cream and a sand selected color; accents and text are as before. Empty states
  show the logo.

## Next

- Landing page formats section, platform logos and MCP tool categories: on
  `feat/landing-formats-mcp`, built and checked locally, not merged or live.
- Delete the old `rec-edit-webpage` repository.
- A custom domain comes later. Browser recordings do not follow to a new domain,
  so users must export them first.

## Not verified by hand

- A recording and 1080p export in the live web app.
- Mac app: the sources, emptied-timeline and Settings changes.
- Real devices: recording with camera and screen on Mac, web and Android.
- A real AI app connected with the setup snippets in Settings → MCP integration.

## Known limits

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
requests, and Start recording opens the app. Web engine: 22 tests passed, and real
Chrome exports from 720p to 4K played with sound. `flutter analyze` and the 159
Flutter tests and Mac tests last passed before this work; no Dart or Swift changed.

Theme and font change (deploy passed; live landing page and app load Inter): `flutter analyze` clean, 159 Flutter tests passed, web app
and landing page built and checked in light mode (library screen and landing top).
Editor, studio, settings, dark mode, Mac and Android not checked by eye.
