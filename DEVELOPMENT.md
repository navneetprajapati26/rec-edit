# RECedit status

Keep this file under 60 lines: current state only. Put phase reports and longer
notes at the end of [docs/HISTORY.md](docs/HISTORY.md).

## Done

Phases 0–11, then (December 2026) web take folders, in-project sources with
per-clip framing, emptied timelines staying empty, and the three-item sidebar with
a single Settings page. All merged to `master` and released to web.

On a branch, not merged: web MP4 export above 720p (H.264 level chosen per export).

## In progress: landing page (branch `feat/landing-page`, not released)

- The Next.js landing page now lives in `landing/`; its old repository will be
  deleted.
- One workflow is set up to publish the landing page at `/rec-edit/` and the
  Flutter app at `/rec-edit/app/` on a push to `master`.
- A custom domain comes later. Browser recordings do not follow to a new domain,
  so users must export them first.

## Not verified by hand

- The live deploy of the landing page and the app at `/rec-edit/app/`.
- Mac app: the sources, emptied-timeline and Settings changes.
- Real devices: recording with camera and screen on Mac, web and Android.
- A real AI app connected with the setup snippets in Settings → MCP integration.

## Known limits

- A Mac project emptied before the `sourcesAdopted` marker existed opens showing
  its recording until it is emptied again.
- There is no button to restore a removed recording to a project.
- Web export gives MP4 only when the browser can encode H.264 and AAC at the chosen
  size; otherwise it gives WebM. Only Chrome on a Mac has been checked.
- An app installed from `/rec-edit/` will open the landing page after the release;
  reinstall it from `/rec-edit/app/`.
- `TESTING.md` describes Phase 8 and its test counts are old.

## Last checks (December 2026)

Landing page work: clean `npm ci` and static builds for `/rec-edit` and an empty base,
the publish steps against a throwaway local repository, and a Flutter web release
build. The assembled site ran locally at `/rec-edit/`: Start recording opened the app
at `/rec-edit/app/` with no failed requests. Not run: Flutter, web engine and Mac
test suites (no app code changed), a real recording, and the GitHub workflow.

Before the landing page work: `flutter analyze` clean, 159 Flutter tests, web engine tests and Mac tests passed.
