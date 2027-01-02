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
- Web MP4 export above 720p; the H.264 level is chosen per export. MIT licence.
- App and landing page both use Inter. Light surfaces step up like the dark ones, with a 3:1 border
  on controls (`test/theme_surface_test.dart`). Use `colorScheme.legible(color)` for colored text and icons.
- Landing page with formats, a studio tour and the MCP tools in 11 categories.
- Dynamic tracks and preset templates (project schema v3, phases 1 and 2).
- App icon and favicons (the wordmark's orange REC circle).

Also released to web in December 2026: free clip dragging, light theme surfaces, a compact Assets
panel, smooth playhead, faster editing and web export, the rename, and the bridge zip `mcp-bridge-v1.1.0`.

Releases for web, Mac and Android, with details at the end of HISTORY: `v1.1.0` (phone as camera,
[plan](docs/PHONE_CAMERA_PLAN.md)), `v1.1.1` (Mac sound fix, MCP permission groups), `v1.2.0` (MCP on clips, voice
clips, folders, export loudness), `v1.2.1` (feature folders, plain Riverpod notifiers).

Release `v1.3.0` (2 January 2027, web, Mac and Android): upload to YouTube from the Mac app, and the MCP tool
`set_thumbnail_from_asset`.

Release `v1.4.0` (2 January 2027, web, Mac and Android): publish Reels to Instagram from the Mac app, and no
second upload by mistake.

Release `v1.5.0` (2 January 2027, web, Mac and Android): LinkedIn posts, and one Publish tab for all three
platforms with uploads in the background and an MCP tool for their texts ([why it looks so](docs/PUBLISH_PROMPT.md)).

## Next

Open work, next phases and checks still to do are in [to-do.md](to-do.md).

## Known limits

- Phone camera in the browser: Chrome and Edge on a computer only. A reloaded page needs a
  new code; press Stop on the phone first.
- Removing silence listens to one sound, mainly the microphone. A cut can remove time where a voice
  clip or music plays, so check the proposal first.
- Voice clips and the approved import and export folders are Mac only.
- YouTube upload is Mac only, and every user needs a client file from their own Google account.
- Instagram Reels are Mac only and need the user's own Meta app, a Page and a professional account.
- LinkedIn posts (Mac): a new sign-in every 60 days, and a new `LinkedInAPI.version` every year.
- Web export gives MP4 only when the browser can encode H.264 and AAC at the chosen
  size; otherwise it gives WebM. Only Chrome on a Mac has been checked.
- A web app installed from the old GitHub address must be reinstalled from
  https://recedit.xyz/app/. Browser recordings made there do not appear on the new domain.

## Last checks (2 January 2027, Publish tab)

Analyze clean; 515 Flutter, 141 Mac, 75 web engine and the Android unit tests passed. The Publish tab was tried with
stand-ins only. All commands: [COMMANDS.md](docs/COMMANDS.md).
