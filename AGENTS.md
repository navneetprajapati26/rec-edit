# RECedit

Local tutorial recorder and non-destructive video editor: record a screen or
window, webcam and mic, edit on a timeline, export MP4. Targets macOS (main), web
and Android. The developer knows Flutter and is learning Swift, Pigeon and native
multimedia: teach through small, working increments.

## Save tokens

- Use the code map below. Do not scan the repository to get oriented.
- Search first (`rg -n`), then read only the lines you need. Several files are
  2,000–4,000 lines; never read one whole without a reason.
- Never read `MCP_TOOLS.md` (about 70k tokens, generated) or `docs/HISTORY.md`
  whole. Search them. Tool definitions live in `lib/features/mcp/domain/catalog.dart`.
- Never read generated code: `lib/generated/`, `*.g.swift`, `*.g.kt`. The source
  is `pigeons/recorder.dart` (calls) and `pigeons/models/` (data types).
- Skip `build/`, `.dart_tool/`, `docs/phase_*` and, in `landing/`, `node_modules/`,
  `.next/` and `out/`, unless the task is about them.
- Keep test output short: send it to a file and show failures and the last line.

## Code map

Flutter UI (`lib/`), state with Riverpod. Every feature uses the same folders, and only those it
needs: `domain/` (models, rules), `application/` (logic for several screens), `data/` (servers,
clients) and `presentation/` (`controllers/`, `screens/`, `widgets/`). What features share is in `core/`.

| Area | Files |
| --- | --- |
| Home, sidebar, recording list | `features/library/presentation/screens/library_screen.dart` |
| Settings page, layout presets | `features/library/presentation/screens/settings.dart` |
| Preferences, presets and project list; shared widgets | `core/workspace/workspace.dart`; `core/widgets/` (YouTube, Instagram and LinkedIn logos in `brand_logo.dart`); theme and cards in `core/theme/desktop.dart` |
| Editor state and commands | `features/editor/presentation/controllers/editor_controller.dart` |
| Edit model: timeline, undo, canvas resize | `features/editor/domain/edit_model.dart` |
| Tracks: order, frames, sound rules, presets, v3 migration | `features/editor/domain/track_model.dart` (Swift and JS copies must match; shared cases in `test/fixtures/track_*.json`) |
| Editor UI | `features/editor/presentation/`: `screens/editor_screen`; in `widgets/`, `timeline_view`, `playhead`, `track_header`, `preset_dialog`, `assets_panel`, `panels`, `layout_controls`, `export_dialog` |
| Recording setup and studio | `setupProvider` in `features/setup/`, `recordingProvider` in `features/studio/`; the test timer in `features/developer/` |
| Phone as camera: laptop code dialog, phone screen | `features/phone_camera/presentation/`: `phone_camera_controller`, `pairing_dialog`, `webcam_screen` |
| Silence removal, speech, analysis queue | `features/silence/`; in `features/editor/`, `presentation/controllers/analysis.dart`, `domain/speech.dart` |
| Publish tab (Mac): each platform's text, check page, uploads in the background, finished messages | `features/publish/`: `publish_texts` (rules, saved as `publishTexts` in the project), `publish_controller` (the uploads, for the whole app), `publish_choices`, `publish_panel`, `publish_notices` (in `main.dart`). Why it looks so: [PUBLISH_PROMPT.md](docs/PUBLISH_PROMPT.md) |
| YouTube upload (Mac): rules, connection and progress; Settings → YouTube | `features/youtube/` (`youtube_settings`, and `youtube_guide` with the same steps as `docs/YOUTUBE_SETUP.md`). Home → YouTube is `youtube_screen`; the link kept per project is `youtube_link_card`, the thumbnail of an uploaded video `youtube_thumbnail_dialog` |
| Instagram Reels (Mac): rules, connection and progress, Settings → Instagram, card in the Publish tab | `features/instagram/`; `instagram_guide` has the same steps as `docs/INSTAGRAM_SETUP.md` |
| LinkedIn posts (Mac): the same parts as Instagram | `features/linkedin/`; `linkedin_guide` has the same steps as `docs/LINKEDIN_SETUP.md` |
| MCP permissions and calls | `features/mcp/application/`: `mcp_state`, `mcp_notifier` (the only place that holds permissions), `integration` (runs the tools); tools in `domain/catalog` (`coreTools` are the ones listed by default), `tools`, `plans`, `inspect`, `control`; folder import and voices in `media_catalog`, `media_tools`; platform texts in `publish_tools` |
| MCP permission groups and dialog | `features/mcp/application/permissions.dart` (groups, hints, tools per permission), `presentation/widgets/permissions_dialog.dart` |
| MCP settings and setup guide | `features/mcp/presentation/widgets/settings.dart`, `web_connection_guide.dart` |
| Platform boundary | `core/platform/`: `services.dart`, `native_backend.dart`, `web_backend.dart` |

Mac engine (`macos/Runner/`): `RecorderBridge.swift` (recording API);
`Media/Recording`, `Capture`, `Composition`, `Preview`; in `Media/Editing`,
`Project.swift` (schema and migration), `ProjectStorageService.swift`,
`EditorSession.swift`, `EditComposition.swift` (timeline rendering),
`ProjectBridge.swift`, `MovieExport.swift`, `LoudnessMeter.swift` (export loudness),
`MediaFolderStore.swift` (approved import and export folders), `VoiceService.swift` (text to speech),
`AudioAnalysisService.swift`, `SpeechAnalysisService.swift`. In `Media/Publishing`, `GoogleSignIn.swift`
(sign-in, Keychain), `YouTubeUploader.swift` (resumable upload, thumbnail), `YouTubeChannelClient.swift`, `YouTubeBridge.swift` (`YouTubeApi`);
`InstagramSignIn.swift` (Meta app, sign-in), `InstagramPublisher.swift`, `InstagramBridge.swift` (`InstagramApi`);
`LinkedInSignIn.swift` (also the API version, which LinkedIn ends after a year), `LinkedInPublisher.swift`, `LinkedInBridge.swift`
(`LinkedInApi`); `AppSecretSheet.swift` (Mac window for an app's id and secret);
`UploadMovie.swift` (the movie for an upload, one at a time, from a copy of the edit).

Web engine: `web/recedit_media.js` (record, edit, export), `recedit_frames.js` (reads movies
in order for export), `recedit_storage.js` (OPFS and IndexedDB), `recedit_mp4.js`.
Android: `android/app/src/main/kotlin/com/recedit/xyz/`.
Phone camera link: `PhoneLink*.swift` and `PhoneCameraSource.swift` (Mac), `PhoneLink*.kt` and
`PhoneWebcam.kt` (phone), `web/recedit_phone.js` and `recedit_phone_worker.js` (browser). All
sides must match `test/fixtures/phone_link_v1.json`.
MCP bridge for web: `tools/recedit_mcp_bridge/`.
App icons and favicons: `xcrun swift tool/make_icons.swift` (source: the wordmark in
`assets/logo/`).
Landing page (Next.js static export): `landing/`; see `landing/DEVELOPMENT.md`.
"FrameCast" is the old product name. Use RECedit everywhere; the old name stays only where it
finds data saved by older versions (`AppFolder`, `recedit_storage.js`, Android storage).

## Commands

Use `fvm` (Flutter 3.50.1). Every command, also for a release: [docs/COMMANDS.md](docs/COMMANDS.md).

| Purpose | Command |
| --- | --- |
| Analyze, test | `fvm flutter analyze --no-pub`, `fvm flutter test --no-pub` |
| Web engine tests | `node --test test/web/recedit_media_test.mjs`, `node --test test/web/tracks_test.mjs`, `node --test test/web/frames_test.mjs`, `node --test test/web/phone_test.mjs` (`--test-force-exit` saves a minute) |
| Mac tests (slow) | `xcodebuild test -workspace macos/Runner.xcworkspace -scheme Runner -configuration Debug -destination 'platform=macOS,arch=arm64' -parallel-testing-enabled NO` |
| Android unit tests | `cd android && ./gradlew :app:testDebugUnitTest` |
| Bridge test | `fvm dart run tools/recedit_mcp_bridge/test/bridge_test.dart` |
| Run | `fvm flutter run -d macos` (or `-d chrome`) |
| Build landing page | `cd landing && npm ci && npm run build` |
| Update the local Mac app, with a backup (RECedit must be closed) | `zsh tool/update_mac_app.sh` |
| After editing Pigeon | `fvm dart run tool/pigeon.dart` |
| After changing tool contracts | `fvm dart run tool/document_mcp.dart` |

Run independent suites in parallel. Run only the suites your change can affect.

**Every push to `master` publishes the public landing page and the web app** at
`app/` (GitHub Pages). Work on a branch unless the user asks to release.

## Product rules

- Default layout "YouTube Tutorial" at 1920 × 1080: screen at (6, 8) in a
  1632 × 1064 aspect-fit box, camera at (1646, 810) in a 262 × 262 aspect-fill
  box, canvas `#0D1721`, 32 px corners. Support independent layout changes,
  preset snapshots, other aspect ratios, backgrounds, and non-destructive
  timeline and microphone edits.
- Preserve original recordings, including legacy flattened movies; keep flattened
  projects editable (timeline, audio, export) with layer controls disabled.
- Store versioned project metadata atomically with a previous valid backup.
  Changing libraries preserves registered locations. Permanent deletion from
  Trash needs explicit confirmation. Validate exports before replacing a file.

## Architecture rules

- UI in Flutter. Commands, ids, metadata, state and errors cross through
  generated Pigeon interfaces; raw frames stay native.
- Mac: ScreenCaptureKit and AVFoundation capture on one host timeline into one
  AVAssetWriter MOV with separate screen, camera and mic tracks. Preview through
  Flutter Texture. Preview, playback and export share Core Image layout
  rendering; AVMutableComposition, AVPlayer and AVAssetReader/Writer.
- Keep capture, composition, encoding and export off the main thread.
- Keep project data in Application Support or a user-authorized library with
  security-scoped bookmarks. Preserve the recording marker and recovery paths.
  Flush pending edits on exit.
- Riverpod: plain `Notifier`s with immutable state and `copyWith`; no `legacy.dart`, code generation
  or hooks. Example: `features/setup/presentation/controllers/setup_controller.dart`. A state is a
  snapshot: read it again after an `await`, and check `ref.mounted` there. Watch only what is shown.
  `EditorController` is the exception: a `ChangeNotifier` that belongs to one open screen.
- `domain` uses only `domain` and the generated Pigeon types.
- `EditorController` lists (`clips`, `tracks`, `assets`, ...) are cached and read-only: take
  `copyItems(...)` before changing one, and never change `edit['clips']` in place. Widgets
  that only show the position listen to `playhead`, not to the controller.
- `dart:io` and `dart:js_interop` only behind conditional imports in
  `lib/core/platform/` and `lib/features/mcp/data/`; no `Platform.isMacOS` in widgets.
- Use `package:material_ui/material_ui.dart`.
- Web recording must not depend on Flutter frames or `requestAnimationFrame`.
  Never call WebM MP4; MP4 comes from WebCodecs and `recedit_mp4.js`.
- No FFmpeg, third-party recording packages, remote backends, cloud services or
  embedded AI generation. The only exceptions: YouTube, when the user uploads or opens the YouTube page, and Instagram and LinkedIn, when the user connects or publishes.

## MCP and privacy rules

- The phone camera is the only feature that opens a port to the local network: only while a
  code is shown or a phone is being paired, and for up to two minutes after the link drops so
  the same phone can return. For one phone, always encrypted, with a one-use code. Keep it separate from MCP and never widen it without asking.
- YouTube: the Mac talks straight to Google, only for a sign-in, an upload, a thumbnail, a new
  publishing time or a disconnect the user starts, and to read their channel while the YouTube page is open. The user brings their own Google client; never put one in this public repository. Keys and
  tokens stay in the Keychain and never reach Flutter, logs or MCP. MCP clients cannot upload. The access would allow deleting videos; RECedit never does that. Sign-in
  uses the system browser, PKCE and a one-time listener on 127.0.0.1. New uploads start as private.
- Instagram: the same rules. The Mac talks straight to Meta, only for a sign-in, a Reel or a disconnect the user
  starts. The user brings their own Meta app; its secret is typed in a Mac window and stays in the Keychain. A Reel
  is public at once, so the check page says so, and nothing is published after a cancel. MCP clients cannot publish.
- MCP clients may write the title, description, tags, caption and post text for each platform. Only the user's click on the
  check page uploads. One upload runs per platform; they do not wait for each other, and a closed editor does not stop them.
- LinkedIn: the same rules, with the user's own LinkedIn app. Posts go only to the user's own profile, and only after the
  user's click (LinkedIn forbids automatic posts). The sign-in comes back to the fixed port 47811 on 127.0.0.1, open only
  while it runs. A post whose answer is lost is never sent again. MCP clients cannot post.
- MCP is optional and off by default, bound to loopback only, authenticated with
  Keychain-backed credentials (pairing code and Bearer token for the web bridge),
  Origin-checked, scoped to permitted projects, and asks before applying changes
  unless automatic application is explicitly on. Starting a recording also asks, unless the user
  chose "Allow all". Permission choices are saved; a damaged saved value never widens access.
- Silence detection stays local and incremental. The UI editor and MCP share
  revision checks and one-step undo. Proposals are temporary until accepted.
- Clients get only bounded, permission-checked stills and derived analysis; never
  raw media, unrestricted paths, deletion of originals, commands or credentials.
- Clients may import from and export to only the two folders the user chose in Settings, by paths
  relative to them. Host paths never leave the app. Voices are the ones installed on the Mac.

## Working agreement

1. Implement only what was asked. Keep changes small, names meaningful, and add
   abstractions only when needed.
2. Check each native API against the deployment target. Preserve sandboxing and
   security controls. Discuss architectural changes before making them.
3. After a change, run the relevant checks and report commands, outcomes and
   blockers, separating executed checks from manual checks still to do.
4. Keep every affected Markdown file current without being asked, in the same change
   as the code. Update `DEVELOPMENT.md` (short) and `to-do.md` (open work), and add details to the end of
   `docs/HISTORY.md`. After a merge or release, correct status lines that are no
   longer true ("not merged", "not verified") and push that docs fix.
5. After completing a **phase** (not a small fix), follow
   [docs/PHASE_HANDOFF.md](docs/PHASE_HANDOFF.md).
