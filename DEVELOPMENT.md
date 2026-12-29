# RECedit status

Keep this file under 60 lines: current state only. Put phase reports and longer
notes at the end of [docs/HISTORY.md](docs/HISTORY.md).

## Done

Phases 0–11, then (December 2026) web take folders, in-project sources with
per-clip framing, emptied timelines staying empty, and the three-item sidebar with
a single Settings page. All merged to `master` and released to web.

On a branch, not merged: web MP4 export above 720p (H.264 level chosen per export).

## Not verified by hand

- Mac app: the sources, emptied-timeline and Settings changes.
- Real devices: recording with camera and screen on Mac, web and Android.
- A real AI app connected with the setup snippets in Settings → MCP integration.

## Known limits

- A Mac project emptied before the `sourcesAdopted` marker existed opens showing
  its recording until it is emptied again.
- There is no button to restore a removed recording to a project.
- `TESTING.md` describes Phase 8 and its test counts are old.

## Last checks (December 2026)

`flutter analyze` clean, 159 Flutter tests, web engine tests and Mac tests passed.
