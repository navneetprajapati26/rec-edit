# RECedit development history

Old phase reports. Search this file; do not read it whole. Current status is in [DEVELOPMENT.md](../DEVELOPMENT.md).

Each row is a separate proposed phase. Begin an implementation phase only on explicit request.

| Phase | Completion criterion | Status |
| --- | --- | --- |
| 0 · Baseline | Inspect the scaffold and tools, document requirements, architecture and phases | Complete |
| 1 · Project foundation | Build the dark macOS shell, session model, dependencies and native media directories | Complete |
| 2 · Typed recorder bridge | Fetch system metadata and exercise native timer callbacks through Pigeon | Complete |
| 3 · Media setup | Check/request native permissions and refresh typed camera, microphone, display and window choices | Complete |
| 4 · Recording and playback | Select devices, preview a single native composite, record synchronized MOV and play in AVKit | Implemented · user verified except 15-minute recording and Activity Monitor checks |
| 5 · Editing and export | Project library, independent layers, non-destructive cuts and MP4 export | Implemented · manual acceptance pending |
| 6 · Local MCP and silence editing | Authenticated MCP tools, local analysis and reversible proposals | Implemented · Mac and client acceptance pending |
| 7 · Desktop workspace and MCP control | Resizable editor, native frame sampling, visual analysis, batch edits and snapshots | Implemented in part · automated checks passed, manual acceptance pending |
| 8 · Cross-platform RECedit | Shared interfaces, responsive UI, Web engine (recording/editing/storage/WebCodecs MP4), MCP bridge, Android Kotlin engine | Implemented · automated checks & builds passed, manual hardware acceptance pending |
| 9 · Scripted camera-only & AI visual track sync | Camera-only recording + teleprompter, on-device speech analysis, non-destructive visual overlay track, bounded MCP upload/sync, QA audit & fixes | Implemented · automated checks & builds passed, manual hardware/MCP acceptance pending |
| 10 · Multi-clip projects, asset pool & AI prompt workflow | Schema v2 project container, lossless v0/v1→v2 migration, multi-clip dynamic timeline & groups, Assets panel, Copy AI Prompt → MCP Right `22` + 15 new tools | Implemented · automated checks, QA audit fixes & builds passed, manual Mac/MCP acceptance pending |
| 11 · Asset folders, focused YouTube Project tab & MCP support | Backward-compatible Schema v2 `assetFolders` & `ProjectAsset.folderId`, YouTube metadata (`description`, `tags`, `customThumbnailPath`), Assets folder UI, focused Project tab with Download/Copy, 13 new MCP tools (205 total) | Implemented · automated checks, QA audit fixes & macOS Debug build passed, manual Mac/MCP acceptance pending |

## Historical Phase 0 baseline

The existing Flutter scaffold uses the package name sr_tool. The project SDK is Flutter 3.50.1 stable with Dart 3.14.0. The shell default is Flutter 3.44.4 with Dart 3.12.2. On this machine, macOS 26.4 on arm64, Xcode 26.4, Swift compiler 6.3 and macOS SDK 26.4 are installed. The Xcode project specifies Swift language mode 5.0 and macOS deployment target 12.0. Riverpod and Pigeon are future dependencies. The existing Flutter widget test exercises the template counter. The native RunnerTests file is a placeholder.

The installed SDK's SCStream.h marks the base screen stream API available from macOS 12.3. Propose raising the minimum to 12.3 when introducing capture. Verify individual symbols and dependency minimums in that phase. If retaining 12.0 support is required, guard the capture feature and report its availability to Flutter.

## Historical Phase 0 proposal

1. A Flutter control calls a Riverpod controller. The controller calls the generated Pigeon host API. Swift owns capture session lifetimes and reports status, errors, source IDs, texture IDs and finished file locations through typed messages.
2. ScreenCaptureKit provides display or window samples. AVFoundation supplies camera and microphone samples. Drive composition from screen frames, reusing the latest camera image. Schedule output ticks if the screen stream pauses on static content so the camera continues moving.
3. Use one Core Image rendering path for preview and recording. Fit the screen without distorting it, center-crop the webcam to a square, apply rounded masks and composite both over navy. Keep spacing, radii and color in the native layout. Exact values await visual review.
4. Render to pooled pixel buffers on a serial media queue, reuse the Core Image context and retain only the latest preview buffer. Synchronize the handoff to the Flutter texture reader. Release replaced buffers when consumers finish. Pass the same composed image to AVAssetWriter while recording, applying bounded backpressure. Align microphone samples and video presentation times to a common timebase.
5. Finalize the writer before passing the file to AVKit. Embed the player view on the main thread. Translate native end-trim selection and subsequent middle cuts into ordered retained source-time ranges. Assemble matching audio and video ranges with AVMutableComposition for preview and AVAssetExportSession for MP4. Preserve the source recording.

## Historical Phase 0 manual check

Launch the scaffold with `~/fvm/versions/3.50.1/bin/flutter run -d macos` and press the increment button. Expect the template counter to advance. Capture controls and permission prompts belong to later phases. If launch fails, compare the active Xcode path and deployment target with the baseline above. Permission, device, A/V sync and export tests belong to their respective phases.

## Phase 0 verification

With ~/fvm/versions/3.50.1/bin/flutter, `analyze --no-pub` reported no issues, `test --no-pub` passed the counter smoke test, and `build macos --debug --no-pub` produced sr_tool.app. Xcode warned that the Flutter Assemble script runs on every build. The first attempt with the shell-default Flutter passed analysis but failed test and build because its Dart compiler was older than the resolved package language version. Interactive launch and hardware checks were not executed.

## Phase 1 · Project foundation

The explicit foundation scope supersedes the original Phase 1 bridge proposal. Riverpod 3.5.0 provides the session state and Pigeon 31.1.0 is installed as a development tool for a later authorized bridge phase. The app starts idle. The enum also represents preparing, previewing, recording, finalizing, editing, exporting and failed. State transitions belong to the features that cause them.

### File responsibilities

| Path | Responsibility |
| --- | --- |
| pubspec.yaml and pubspec.lock | Declare runtime and development dependencies and lock compatible resolved versions. |
| lib/main.dart | Install ProviderScope and configure the RECedit dark app theme. |
| lib/features/studio/session_state.dart | Define the session enum, display labels and initial-state provider. |
| lib/features/studio/studio_screen.dart | Watch the provider and display the session label. |
| test/widget_test.dart | Exercise the idle launch state and the UI with an overridden provider. |
| macos/Runner/MainFlutterWindow.swift | Install the Flutter view controller, size the window content to 1100 × 700 points and center it. |
| macos/Runner/Configs/AppInfo.xcconfig | Set the macOS product name to RECedit. |
| macos/Runner.xcodeproj/project.pbxproj and its shared Runner.xcscheme | Set the deployment target to 14.0 and align product references, test host and scheme with the app name. |
| macos/Runner/Media/{Capture,Composition,Recording,Preview,Editing}/.gitkeep | Preserve the five directories for future Swift sources. Placeholders have no runtime behavior. |
| DEVELOPMENT.md | Track phase scope, verification and the manual handoff. |

### Startup and ownership

AppKit loads MainFlutterWindow from the nib. Swift's `override func awakeFromNib()` specializes an inherited lifecycle callback, and `super.awakeFromNib()` calls its inherited implementation. The native window retains its FlutterViewController through contentViewController. AppKit window operations run on the main thread. The Dart entry point installs the provider scope and the studio watches sessionStateProvider. The idle label is rendered entirely in Flutter. There is no cross-language application call, media queue or frame allocation in this phase.

The minimum of macOS 14 accommodates the base ScreenCaptureKit stream API (12.3) and is supported by the installed 26.4 SDK and host. Future phases must still check individual APIs. MainFlutterWindow.swift is already in Runner's Sources build phase. When introducing a Swift file in one of the media directories, add it to Runner target membership and verify Compile Sources and the macOS build.

### Manual acceptance

Use `~/fvm/versions/3.50.1/bin/flutter run -d macos`. Expect a centered, resizable RECedit window with dark content and “Session · Idle”. Resize it and check that the title and status remain centered. An older shell-default SDK can cause language-version failures. A Mac below 14 cannot launch this build. If a future native class is missing at compile time, inspect Runner target membership.

### Executed checks

With Flutter 3.50.1, `flutter analyze` reported no issues, `flutter test` passed both widget tests, and `flutter build macos` produced the release RECedit.app. The built bundle's LSMinimumSystemVersion is 14.0. Interactive window appearance and launch on a physical macOS 14 installation remain manual checks.

## Phase 2 · Typed recorder bridge

Run the generator from the repository root with the SDK pinned in .fvmrc. The installed Pigeon version is 31.1.0. Regenerate both outputs together whenever the contract changes.

```sh
fvm dart run pigeon --input pigeons/recorder.dart
```

| Changed file | Responsibility |
| --- | --- |
| pigeons/recorder.dart | Source contract, data model and output locations. |
| lib/generated/recorder.g.dart and macos/Runner/Recorder.g.swift | Generated types, codecs, clients, protocols and registration. Edit the source contract and regenerate. |
| macos/Runner/RecorderBridge.swift | Implements the generated Swift host protocol, reads system metadata and owns the periodic task. Native version means the bundle's marketing version. Display count means screens visible to AppKit. |
| macos/Runner/MainFlutterWindow.swift | Connects the host handler and callback client to the window's Flutter engine and cleans up on close. |
| macos/Runner.xcodeproj/project.pbxproj | Includes both new Swift sources in Runner's Compile Sources. |
| lib/features/developer/developer_controller.dart | Riverpod-owned controller for commands, replies, callback registration, state and errors. |
| lib/features/developer/developer_panel.dart and lib/features/studio/studio_screen.dart | Display diagnostic controls, native values, tick count and errors in the scrollable studio. |
| DEVELOPMENT.md | Tracks the new Phase 2 and moves pending capture and editing phases down one place. |

### The two directions

A button calls the controller, which awaits a generated HostApi client. The engine's BinaryMessenger carries an encoded message over a named channel. In Swift, RecorderHostApiSetup installs handlers that decode the call and invoke RecorderBridge. A Swift protocol is a set of method requirements. Conforming to the generated protocol lets the compiler check the handwritten implementation against the contract.

For a tick the direction reverses. Swift awaits the generated RecorderFlutterApi client. On the Dart side, RecorderFlutterApi.setUp registers the controller as the callback receiver. It updates the latest tick and notifies Riverpod listeners, rebuilding the developer panel. Native errors have a separate callback. If the engine itself is unreachable, callback delivery can fail and the timer logs the original failure locally.

### Ownership and scheduling

The window retains the bridge. Closing it cancels the timer and unregisters the host handlers. The bridge owns one cancellable Swift Task. Its capture list captures the callback client independently of the bridge, avoiding a bridge-to-task-to-bridge retain cycle. Restart replaces the task. Stop cancels it, and deinit is a final cleanup safeguard. MainActor keeps platform messaging on the main thread. The clock sleep suspends the task between callbacks. Riverpod disposes the controller when its panel goes away, unregistering Dart callbacks and requesting timer cleanup.

### Manual check

Launch with `fvm flutter run -d macos`. Select **Get system information** and check the computer name, OS version, architecture, display count and native app version. Select **Start timer** and watch 0 advance to 1, then 2. Stop, wait two seconds and confirm the value holds. Start again and confirm it resets. Close the window while running and relaunch. Expect an idle session and a zero tick.

If a channel connection fails, fully rebuild and relaunch after Swift or schema changes. Verify that both bindings came from the same generator run, that Runner compiles both Swift files, and that both endpoints register on the same engine. Hot reload does not recompile Swift.

### Verification

Analysis passed, both existing widget tests passed and the release macOS app built. A temporary debug entry point ran against the real macOS engine and exercised both generated APIs through the controller. It checked populated metadata and version, received ticks 1 and 2 in two separate runs, and confirmed the displayed state stayed at 2 after stop. Visual button interaction, closing the window mid-tick and error injection remain manual checks.

## Phase 3 · Native permissions and media discovery

The studio opens a temporary Media setup route. Opening it checks effective access and lists authorized sources. Only an individual Request action asks for consent. Refreshing, returning from Settings or reopening the route re-reads current devices. The choices live for the lifetime of the setup route. A disappeared selection clears on refresh and the UI explains its removal.

| Files | Responsibility |
| --- | --- |
| pigeons/recorder.dart | Extends RecorderHostApi with checks, individual requests, four typed device queries and an aggregate refresh. |
| lib/generated/recorder.g.dart and macos/Runner/Recorder.g.swift | Generated codecs, models and host bindings. Regenerate with the Phase 2 command. |
| macos/Runner/PermissionManager.swift | Maps AVFoundation runtime authorization states and Core Graphics screen-access preflight/request results. |
| macos/Runner/DeviceDiscoveryManager.swift | Isolates enumeration in a Swift actor. Uses AVFoundation discovery sessions and a single ScreenCaptureKit shareable-content snapshot per full refresh. |
| macos/Runner/RecorderBridge.swift and macos/Runner.xcodeproj/project.pbxproj | Route generated calls to the services and compile both files into Runner. |
| macos/Runner/Info.plist | Explains camera and microphone use in the privacy prompts and opts into Continuity Camera discovery. |
| macos/Runner/DebugProfile.entitlements and Release.entitlements | Keep App Sandbox enabled and permit camera and audio-input access in signed builds. |
| lib/features/setup/setup_controller.dart | Owns the permission snapshot, inventory, selections and refresh lifecycle through Riverpod. |
| lib/features/setup/setup_screen.dart and lib/features/studio/studio_screen.dart | Present per-permission actions, source dropdowns and recovery guidance, and link setup from the studio. |
| test/setup_controller_test.dart | Check selection reconciliation and partial discovery results using a fake host. |
| DEVELOPMENT.md | Track this phase and its acceptance criteria. |

### How the boundary works

Info.plist descriptions explain the purpose of camera and microphone access in the system dialog. Signed entitlements permit a sandboxed process to use those hardware capabilities. Runtime privacy authorization is the user's current decision for the app. Screen recording uses the Core Graphics privacy request with ScreenCaptureKit enumeration. A false preflight means access is unavailable in this process. It cannot distinguish first use, prior denial and a grant awaiting relaunch.

Flutter calls the generated host client. RecorderBridge forwards the call to the permission service or discovery actor, then Pigeon returns typed results to Riverpod. Swift's actor serializes isolated inventory work away from the UI. The request method uses @MainActor for system prompt interaction. The bridge owns the services; snapshots hold identifiers and labels, and native discovery objects are local to enumeration. No capture streams or sessions are started.

Camera and microphone choices use AVFoundation uniqueID. Displays prefer a Core Graphics display UUID and fall back to the current display ID. A window's WindowServer ID applies to that live window; reopening the same document may produce a new ID. The window dropdown includes on-screen, normal-layer application windows outside RECedit. A screen enumeration error leaves camera and microphone results available.

### Manual acceptance

Run `fvm flutter run -d macos` and open **Media setup**. Check each permission before requesting it. Request each independently. Verify denial and restricted-device messaging, and enable denied access under System Settings → Privacy & Security when desired. After a screen grant, quit RECedit completely and reopen if preflight or enumeration still fails. A hot reload does not restart the macOS process.

Select sources, unplug a device or close the selected window, and press **Refresh devices**. Verify the missing selection clears, other valid selections survive, and empty categories have disabled dropdowns. Reconnect and refresh. Compare displays and windows against the visible desktop. Hardware tests and changes to privacy settings require manual execution.

### Phase 3 verification

`fvm flutter analyze` found no issues. `fvm flutter test` passed all four tests, including two fake-host discovery tests. Both `fvm flutter build macos --debug` and `fvm flutter build macos` succeeded. Inspection with codesign confirmed App Sandbox, camera and audio-input entitlements in both signed bundles. Live permission dialogs, physical device changes and screen access after relaunch remain manual checks.

## Phase 4 · Recording and playback report

The combined phase replaces the earlier separate capture, composition, recording and playback milestones. It ends at local MOV playback. The current attachment contains numeric layout instructions only. The compositor follows those values. Visual comparison against the intended reference remains open.

### Reading order and file inventory

Read the architecture first, then lifecycle and Pigeon to understand ownership. Trace a camera frame through synchronization, composition and texture delivery. Follow the same frame through encoding and playback. All paths in the native media column below are relative to macos/Runner/Media.

| Guide | Implementation and responsibility |
| --- | --- |
| [01 Architecture](phase_4/01_recording_architecture.md) | lib/features/studio/studio_screen.dart and session_state.dart display the preview, session status, controls and playback. lib/features/setup/setup_controller.dart keeps a single display or window selection. |
| [02 Camera](phase_4/02_camera_capture.md) | Capture/CameraCaptureManager.swift builds and tears down the shared AVFoundation session. |
| [03 Screen](phase_4/03_screen_capture.md) | Capture/ScreenCaptureManager.swift filters and monitors the source. macos/Runner/DeviceDiscoveryManager.swift shares the display ID lookup. |
| [04 Microphone](phase_4/04_microphone_capture.md) | CameraCaptureManager also delivers PCM to the synchronizer, which computes meter levels. |
| [05 Composition](phase_4/05_video_composition.md) | Composition/VideoLayout.swift defines rectangles and fit math. Composition/VideoCompositor.swift renders the shared Rec.709 image. |
| [06 Timing](phase_4/06_frame_synchronization.md) | Recording/FrameSynchronizer.swift converts clocks, schedules frames, bounds inputs and serializes writer operations. |
| [07 Texture](phase_4/07_flutter_texture.md) | Preview/PreviewTexture.swift manages the shared Flutter pixel buffer. |
| [08 Encoding](phase_4/08_video_encoding.md) | Recording/VideoWriter.swift writes and validates H.264/AAC MOV files. |
| [09 Pigeon](phase_4/09_pigeon_communication.md) | pigeons/recorder.dart defines the contract. lib/generated/recorder.g.dart and macos/Runner/Recorder.g.swift are generated. macos/Runner/RecorderBridge.swift forwards commands. lib/features/studio/recording_controller.dart and lib/features/developer/developer_controller.dart share a single receiver. |
| [10 Lifecycle](phase_4/10_recording_lifecycle.md) | Recording/RecordingManager.swift owns transitions. macos/Runner/MainFlutterWindow.swift and AppDelegate.swift register services and coordinate shutdown. macos/Runner.xcodeproj/project.pbxproj includes the native sources. |
| [11 Playback](phase_4/11_video_playback.md) | Preview/PlayerFactory.swift creates the native AVPlayerView and handles playback commands. |
| [12 Performance](phase_4/12_memory_and_performance.md) | Performance review, resource bounds, profiling and diagnostic counters. |
| Tests | macos/RunnerTests/RunnerTests.swift covers geometry, time, state, texture, encoding and playback. test/setup_controller_test.dart checks source selection and refresh. |
| Tracker | DEVELOPMENT.md records the revised roadmap and acceptance report. |

### Verification

The following commands ran successfully from the project root.

```sh
fvm dart run pigeon --input pigeons/recorder.dart
fvm flutter analyze
fvm flutter test
fvm flutter build macos --debug
fvm flutter build macos
xcodebuild test -workspace macos/Runner.xcworkspace -scheme Runner -configuration Debug -destination 'platform=macOS,arch=arm64' -parallel-testing-enabled NO
```

Analysis reported no issues. Five Flutter tests and five native tests passed. Native tests ran the real compositor, simulated a static screen with repeated inputs and a test texture registry, checked cleanup and invalid recording before preview, encoded a generated frame and 44.1 kHz mono silence, reopened the MOV, decoded video and verified AVPlayer time advanced. These tests do not measure camera or screen quality, audible narration, long-session sync, actual Flutter texture rendering or real-world throughput.

The debug application launched directly. macOS privacy preflight did not report granted access to camera, microphone or screen for that build. Live capture, actual device loss, minimization and repeat hardware sessions remain unverified. No privacy settings were changed.

### Manual acceptance checklist

1. Launch the current app directly with `open build/macos/Build/Products/Release/RECedit.app`. Open Media setup. Grant each required permission and quit and reopen this same build if requested.
2. Select a camera, microphone and display. Return using the back arrow. Start preview. Check the fitted screen, rounded corners, navy margins, camera crop and responsive microphone meter. Verify RECedit is excluded.
3. Leave the screen static while moving in front of the camera. Stop preview, switch a device and preview again. Repeat with a window.
4. Start recording, clap visibly and speak. Minimize RECedit, work in Android Studio, return, clap again and stop. Wait for Saving recording to complete.
5. Listen for sync at both claps. Verify seeking, play/pause, replay, fullscreen, total duration and Reveal in Finder. Verify the MOV has 1080p H.264 video and AAC narration.
6. Record another video without relaunching. Confirm both files remain in Application Support/RECedit/Recordings inside the application container.
7. On disposable takes, close a selected window, disconnect an external device, deny access and retry, and quit while recording. Check cleanup and any recovered movie. Use a controlled low-space test volume for storage failure tests.
8. Run a longer take and compare the debug FPS and drop counters with memory use, CPU/GPU load and audible sync.

### Five review questions

1. Why does starting all streams at independent zero times lose microphone timing?
2. How can a static screen produce a moving webcam at 30 FPS?
3. Who retains the rendered pixel buffer while Flutter and AVAssetWriter use it?
4. Why does a main-actor recorder need a transition guard across await?
5. Why does playback wait for finishWriting and track validation?

## Phase 5 implementation report

The developer verified Phase 4 except for the 15-minute tutorial and Activity Monitor memory check. Both remain pending. Earlier verification notes describe the builds tested at that time.

### Workflow and ownership

RECedit opens the searchable recording library. New Recording retains the existing device selection, permission checks, live composited preview and minimized recording workflow. Choose a preset and adjust the layout before recording. Stop finalizes the project and opens the editor. Adjust layers, background, audio and timeline, then close and resume later or render an MP4. Export leaves the sources and edit decisions available for another version.

1. Flutter sends settings and commands from Riverpod through generated Pigeon methods. Project documents and layout snapshots cross as JSON strings. Swift validates documents. Pixels stay in native buffers exposed through Flutter textures.
2. ScreenCaptureKit and AVFoundation feed the existing bounded scheduler. The live preview uses Core Image. AVAssetWriter now stores independent H.264 screen and camera tracks plus AAC microphone audio in one fragmented MOV with shared timing. This preserves pixels for later layout changes.
3. The sandbox default is Application Support/RECedit/Projects/<UUID>/. Use Reveal in Finder to locate it. Media/sources.mov holds the take. project.json stores track timing, layout and retained ranges. Backups/previous.json protects the previous document. Cache and thumbnail.jpg are derived. A custom folder applies to future projects and uses a security-scoped bookmark. Earlier RECedit movies and imports are copied into managed storage, requiring additional disk space.
4. The editor maps edited milliseconds to retained source intervals. AVMutableComposition inserts corresponding track intersections and preserves offsets. A custom AVVideoCompositing implementation applies shared Core Image transforms and masks. AVPlayer feeds the editor texture. Preview and MP4 export use the same composition and audio mix.
5. Swift Codable supplies JSON encoding and decoding. An actor serializes storage changes. The main actor owns panels and player lifetime. Revision checks coalesce saves with a 450 ms delay and normal quit requests a flush. A serial compositor and background reader/writer keep rendering off the UI thread. Export writes a temporary file and validates it before replacement. AVAssetReader and AVAssetWriter provide codec and bitrate control.

### File guide

| Files relative to the indicated directory | Responsibility |
| --- | --- |
| lib/main.dart | Theme and library entry point |
| lib/features/library/library_screen.dart, workspace.dart, settings.dart | Library navigation and actions, Riverpod state and thumbnails, device and storage defaults and presets |
| lib/features/setup/setup_controller.dart, setup_screen.dart, studio/studio_screen.dart | Device defaults, setup panel, live layout and recording handoff |
| lib/features/editor/edit_model.dart, editor_controller.dart | Range arithmetic, layouts and bounded undo history, playback coordination and saves |
| lib/features/editor/editor_screen.dart, layout_controls.dart, timeline_view.dart, export_dialog.dart | Player and shortcuts, layer controls, waveform and trim gestures, export options and progress |
| pigeons/recorder.dart, lib/generated/recorder.g.dart, macos/Runner/Recorder.g.swift | Contract and generated clients and handlers |
| macos/Runner.xcodeproj/project.pbxproj, macos/Runner/MainFlutterWindow.swift, AppDelegate.swift, DebugProfile.entitlements, Release.entitlements | Runner source membership, bridge registration, quit handling and sandboxed file access |
| macos/Runner/Media/Capture/ScreenCaptureManager.swift | Screen resolution cap |
| Media/Recording/FrameSynchronizer.swift, RecordingManager.swift, VideoWriter.swift under Runner | Timed sample handoff, project lifecycle and multitrack encoding |
| Media/Composition/VideoCompositor.swift, LayerRenderer.swift | Live texture rendering and shared layer geometry and styling |
| Media/Editing/Project.swift, ProjectStorageService.swift, ProjectBridge.swift | Versioned model, file operations and recovery, native panels and commands |
| Media/Editing/EditComposition.swift, EditorSession.swift, MediaCache.swift, MovieExport.swift | Timeline and compositor, player and saves, thumbnails and waveform, MP4 pipeline |
| test/widget_test.dart, test/editor_test.dart, macos/RunnerTests/RunnerTests.swift | Flutter navigation, edit logic and native fixture tests |
| AGENTS.md, DEVELOPMENT.md, docs/phase_5/01 through 12 | Working agreement, acceptance report and architecture lessons |

### Executed checks

| Command | Result |
| --- | --- |
| `fvm dart run pigeon --input pigeons/recorder.dart` | Generated both bindings |
| `fvm flutter analyze` | No issues |
| `fvm flutter test` | 8 passed |
| `xcodebuild test -workspace macos/Runner.xcworkspace -scheme Runner -configuration Debug -destination 'platform=macOS,arch=arm64' -parallel-testing-enabled NO` | 6 passed |
| `fvm flutter build macos --debug` | Passed |
| `fvm flutter build macos` | Passed, 46.9 MB release bundle |

Checked release entitlements for sandbox, user-selected file access and bookmarks. Generated fixtures exercised multitrack recording, static content, timestamps, invalid transitions, project migration, backup recovery, missing media, paused playback, autosave, library operations, thumbnails, waveform, cuts, flattened reimport and 720p H.264 export. Checks included decoded pixels and audio metadata. Early cancellation preserved the existing file. CoreMedia emitted diagnostics during fixture tests. Synthetic audio cannot establish audible synchronization.

### Manual acceptance on the Mac — all pending for Phase 5

Launch the same build each time with `open build/macos/Build/Products/Release/RECedit.app`. If macOS requests a restart after granting screen access, quit RECedit completely and reopen that build.

- [ ] Check previous recordings in the library. Open an old flattened movie and verify playback and cuts. Independent layer controls require separate source tracks.
- [ ] Select a screen or window, camera, microphone and YouTube layout. Compare preview with the intended framing.
- [ ] Record a 15-minute Android Studio tutorial with RECedit minimized. Clap on camera near both ends.
- [ ] Track memory in Activity Monitor during recording and after stopping. Investigate sustained growth across repeated takes.
- [ ] Stop and confirm automatic editor opening. Check both claps for audio drift and verify webcam motion during static screen content.
- [ ] Resize the webcam, move the screen, change color and corner radius. Save and reapply a custom preset.
- [ ] Trim both ends, remove multiple middle segments, undo and redo. Play across every cut and check sound and picture.
- [ ] Quit without exporting, reopen the project and verify all saved edits. Continue editing.
- [ ] Export MP4 through the save panel. Open externally in QuickTime Player and verify duration, framing, cuts, sync and sound. Reopen the source project and export another version. Confirm earlier recordings remain accessible.
- [ ] Cancel during active encoding over a disposable existing destination. Verify the original destination and project remain intact.
- [ ] Choose external storage, quit, safely eject it and relaunch. Check offline reporting. Reconnect and verify access after relaunch.
- [ ] Exercise HEVC and 4K on supported hardware. Check real device disconnects and recovery with disposable projects.

### Limits and debugging

Undo history lasts for the session. Reopening restores the saved decisions. Shared background images live in RECedit/Backgrounds and must accompany projects moved to another Mac. Presets are app preferences. Fragmentation improves interrupted recording recovery only when readable samples survive. Restore missing media before trying metadata recovery. Codec support and throughput depend on hardware. Source frame rate selection rounds to an integer. Recheck available space before imports and exports.

Start with [architecture](phase_5/12_final_architecture.md), then read lessons 01, 03, 02, 08, 07 and 10. Follow Project.swift → ProjectStorageService.swift → VideoWriter.swift → edit_model.dart → EditComposition.swift → EditorSession.swift → MovieExport.swift.

### Review questions

1. Why preserve the original offsets of all three tracks?
2. How does a playhead position map back to source time after two cuts?
3. Which layout values should remain unchanged when switching output resolution?
4. How do the storage actor, revision checks and atomic writes protect different parts of a save?
5. When can an export safely replace an existing destination?

## Phase 5 follow-up · live layout and frame trimming

Implemented automatic live view after source selection, editable placeholders, live layer updates, explicit window targeting for minimize, frame stepping, viewport-based timeline rendering, playhead zoom and split selection. See [studio controls](phase_5/06_layout_editor.md) and [frame trimming](phase_5/08_timeline_editing.md).

Regenerated Pigeon and reran the verification commands above. Analysis was clean, 9 Flutter tests and 6 native tests passed, and debug and release builds succeeded (47.1 MB release). Tests cover a portrait texture change during synthetic preview and a one-frame trim with undo. Verify live camera and background changes, minimize from windowed and full-screen modes while recording, and compare real playback with exported cut boundaries. The previous hardware checklist remains pending.

## Phase 6 · Local MCP and silence editing

See the [learning guide, setup examples, tool reference and troubleshooting](phase_6/README.md). The local editor works independently of the server. The optional server starts only on explicit enablement. The library and editor share one Riverpod integration instance and one authoritative editor session. No source movie is rewritten.

| Files | Responsibility |
| --- | --- |
| pubspec.yaml and pubspec.lock | Pin the resolved Dart MCP SDK and stream adapter dependency |
| lib/features/mcp/server.dart, tools.dart, integration.dart, settings.dart | Authenticated transport, schemas, scoped dispatch and activity, controls |
| tool/framecast_stdio.dart | Local stdio forwarding for clients without HTTP support |
| lib/features/library/library_screen.dart and settings.dart | Open a permitted project using existing navigation and expose MCP settings |
| lib/features/silence/proposal.dart and panel.dart | Protected cuts, overlap and exclusion logic, modes and review controls |
| lib/features/editor/analysis.dart, editor_controller.dart, edit_model.dart | Analysis progress, cancellation, revision guards, preview and undo coordination |
| lib/features/editor/editor_screen.dart and timeline_view.dart | Editor actions, preview state and highlights |
| pigeons/recorder.dart, lib/generated/recorder.g.dart and macos/Runner/Recorder.g.swift | Typed request and result models, credentials, temporary playback and shutdown callbacks |
| macos/Runner/Media/Editing/AudioAnalysisService.swift | Streaming AVAssetReader PCM windows, quiet-run detection, cache, progress and Keychain operations |
| macos/Runner/Media/Editing/ProjectBridge.swift and EditorSession.swift | Bind the active recording, coordinate shutdown and install temporary player timelines |
| macos/Runner.xcodeproj/project.pbxproj and macos/Runner/Release.entitlements | Register Swift source and enable the sandboxed listener in Release. Debug already had this entitlement |
| test/mcp_test.dart, test/silence_editor_test.dart and macos/RunnerTests/RunnerTests.swift | Protocol, access, history, timing, audio and preview tests |
| AGENTS.md, DEVELOPMENT.md and docs/phase_6/README.md | Development boundaries, results and learning guide |

### Manual acceptance still pending

- [ ] With MCP off, analyze a real tutorial with quiet speech, keyboard noise, long pauses and existing cuts. Cancel midway and retry. Check speech boundaries and sync at each proposed join.
- [ ] Exclude one cut, preview, restore and close without applying. Reopen and verify unchanged edits. Apply the selection, undo once, redo, save and reopen. Export and verify audio, webcam and screen externally.
- [ ] Enable the packaged app listener, check Keychain prompts, connect an actual desktop assistant, authorize one project and verify inaccessible projects remain hidden. Check default write denial, Reject and Approve. Rotate credentials, reconnect and verify shutdown frees the port.
- [ ] Inspect memory and CPU during long media analysis. Earlier 15-minute recording and Activity Monitor checks remain outstanding.

### Review questions

1. Which component negotiates MCP capabilities and which component validates local authorization?
2. How does a microphone track starting late affect source and edited timestamps?
3. Why does a 300 ms pause floor sometimes leave 450 ms?
4. How can the player preview a cut without triggering project autosave?
5. What invalidates a proposal and what makes its accepted cuts a single undo operation?

### Phase 6 executed checks

- `fvm dart run pigeon --input pigeons/recorder.dart` generated both interfaces. Pigeon emitted one trailing space in the generated Dart file. The generated file was left intact.
- `fvm flutter analyze` reported no issues. `fvm flutter test` passed 12 tests. The SDK client spawned the real stdio bridge, initialized through the authenticated loopback server with a test token and test dispatcher, listed 16 tools and called tools. Tests checked bad tokens, Origin, occupied port, stop and restart. A separate widget test exercised real editor dispatch with a simulated native API, proposed cuts, preview, local approval, stale rejection and undo/redo.
- `xcodebuild test -workspace macos/Runner.xcworkspace -scheme Runner -configuration Debug -destination 'platform=macOS,arch=arm64' -parallel-testing-enabled NO` passed 7 tests. Added quiet-window fixtures, generated MOV audio reading across retained spans, cache reuse and invalidation, cancellation and temporary playback restoration. A test variable naming collision was corrected before the passing run.
- `fvm flutter build macos --debug` and `fvm flutter build macos --release` succeeded. Release size was 48.5 MB. Checked signed entitlements with codesign. The sandbox and network server entitlement are both present.

## Phase 7 · Desktop workspace and MCP control

See [the architecture and manual checklist](phase_7/README.md), [tool reference](../MCP_TOOLS.md) and [workflow examples](../MCP_EXAMPLES.md). Changes span the Flutter desktop shell, studio and library, shared editor controller and command validation, MCP transport and dispatch, Pigeon frame sampling bridge, Swift project metadata, renderer, cache, preview and export. The new Swift sampler belongs to Runner. Project files retain the original source media.

### Executed

- `fvm dart run pigeon --input pigeons/recorder.dart` generated both bindings. The generated Dart file has a trailing space at line 2377 reported by git diff --check. Left generated output intact.
- `fvm dart run tool/document_mcp.dart` generated 159 entries and schema-validated each example argument object. This checks the shapes, not live execution of every tool.
- `fvm flutter analyze` completed cleanly after fixing documentation generator lints.
- `fvm flutter test` passed 15 tests including workspace sizing at 940 × 640 and 1440 × 900, layout and timeline controls, proposal permissions, snapshot restoration, image rendering and HTTP/stdio SDK transport. The transport test uses a fixture handler.
- `xcodebuild test -workspace macos/Runner.xcworkspace -scheme Runner -configuration Debug -destination 'platform=macOS,arch=arm64' -parallel-testing-enabled NO` passed 7 Swift tests. Generated video exercises actual native track and composite sampling, including time zero on individual tracks.
- `fvm flutter build macos --debug` and `fvm flutter build macos --release` succeeded.

### Remaining checks and limitations

Keep earlier manual checks open, especially a 15-minute recording and Activity Monitor profiling. Verify real devices, older libraries, end-to-end control from a connected third-party assistant, permission revocation, and frame correspondence between the actual preview, MCP images and exported MP4. The SDK transport and native sampler have separate automated coverage.

Editor screenshots reconstruct the program monitor and timeline. Original composites from old projects without saved initial geometry use the tutorial preset. Independent layer transforms require separate tracks. Rotation, anchors, shadows and layer reordering are unsupported. Recording tools depend on the studio being open. Local start approvals and export destination selection are intentional. Analysis and export use status polling and cancellation. Full client progress notifications and an MCP documentation resource remain outstanding.


## Phase 8 · Cross-platform RECedit report

See [docs/phase_8/](phase_8/01_cross_platform_architecture.md) (20 architecture and learning guides) and [TESTING.md](../TESTING.md) (executed automated checks vs pending manual device tests).

### Summary
- **Branch**: `feat/phase-8-cross-platform` (preserving all prior uncommitted work from `master`).
- **Phase 8A**: Centralized platform interfaces (`lib/core/platform/capabilities.dart`, `services.dart`, `responsive.dart`, `portable_project.dart`, `media_widgets*.dart`, `platform_selection.dart`, `native_backend.dart`, `web_backend.dart`). Only 4 `*_io.dart`/`native_backend.dart` files inside `lib/` import `dart:io`.
- **Phase 8B**: Responsive design across compact (`< 600 px`), medium (`600–899`), expanded (`900–1199`), desktop (`1200–1599`), and large desktop (`>= 1600`) for `LibraryScreen`, `StudioScreen`, `EditorScreen`, and `TimelineView`.
- **Phase 8C–8E**: Modern `dart:js_interop` Web engine (`web/framecast_storage.js`, `web/framecast_mp4.js`, `web/framecast_media.js`) delivering `getDisplayMedia`/`getUserMedia` independent multi-stream `MediaRecorder` capture, background-safe recording, OPFS + IndexedDB persistence, File System Access API folder/save support, Web Audio waveform & adaptive silence detection, arbitrary-timestamp frame extraction, and WebCodecs H.264/AAC ISO BMFF MP4 export (with honest WebM fallback).
- **Phase 8F**: Standalone pure-Dart loopback MCP bridge (`tools/framecast_mcp_bridge/`) with one-time pairing codes, Origin validation, Bearer token auth, HTTP + stdio MCP, and WebSocket image forwarding. Browser pairing UI added to `McpSettings`.
- **Phase 8G–8H**: Pigeon Kotlin codegen (`Recorder.g.kt`) plus native Android services (`PermissionManager`, `DeviceDiscoveryManager`, `RecordingForegroundService`, `ScreenCaptureService`, `CameraCaptureService`, `AudioCaptureService`, `RecordingManager`, `ProjectStorageService`, `AudioAnalysisService`, `VideoExportService`, `RecorderBridge`, `ProjectBridge`, `MainActivity`).
- **Phase 8I**: 31/31 Flutter tests passing (including 10 responsive viewports for `LibraryScreen` and 4 for `EditorScreen`), standalone MCP bridge test passing, macOS release and Web release (with Wasm dry run) built cleanly.

## Phase 9 · Scripted Camera-Only Recording & AI Visual Track Sync

- **Branch**: `feat/phase-9-scripted-camera-ai-sync` (branched from `master`).
- **Orchestration**: Implemented across four sequential sub-phases (A → D) using parallel specialist subagents (`macos-media-engineer`, `flutter-engineer`, `mcp-engineer`), followed by an independent read-only `qa-bug-evaluator` audit and targeted bug-fix pass.
- **Sub-Phase A · Script & Camera-Only Recording**: Added `CaptureMode` (`screenCamera` / `cameraOnly`), `recordingMode`, `ProjectScript`, and `updateScript`/`updatePreviewScript` across Pigeon, macOS Swift (`Project.swift`, `ProjectStorageService.swift`, `VideoCompositor.swift`, `VideoWriter.swift`, `FrameSynchronizer.swift`, `RecordingManager.swift`, `EditComposition.swift`, `FrameSampler.swift`, `EditorSession.swift`, `ProjectBridge.swift`, `RecorderBridge.swift`), Flutter Studio/Editor (`setup_controller.dart`, `studio_screen.dart` with pure-Flutter teleprompter, `edit_model.dart` with `'Camera + Visual Slot (AI)'` preset, `layout_controls.dart`, `editor_screen.dart`, `timeline_view.dart`), Web, and Android.
- **Sub-Phase B · Local Voice & Narration Analysis**: Added `SpeechAnalysisService.swift` (strictly on-device `SFSpeechRecognizer`, `NSSpeechRecognitionUsageDescription`, `Cache/transcript.json`, 50 ms energy envelope, cancellation/progress), pure-Dart alignment/beat helpers (`lib/features/editor/speech.dart`), `SpeechOperation` tracking (`analysis.dart`, `editor_controller.dart`), `maxLength`/`minLength` schema validation fix (`tools.dart`), MCP rights `19` (`Edit project script`) and `20` (`Analyze speech and transcripts`, both default-off in `ask`), and 5 narration tools (`get_project_script`, `set_project_script`, `analyze_speech`, `get_transcript`, `get_narration_segments`).
- **Sub-Phase C · Non-Destructive Visual / AI Overlay Track**: Added `VisualClip` (`relativeMediaPath` strictly validated under `Media/Visuals/<uuid>.<ext>`), `importVisualClip`, `VisualUploadService` codec allowlist, segmented `AVMutableComposition` instruction scheduling with audio mix across `EditComposition.swift` and `MovieExport.swift`, clean camera-only gap handling, timeline drag/trim/undo (`timeline_view.dart`, `editor_controller.dart`, `edit_model.dart`), and `VisualClipInspector` (`layout_controls.dart`, `editor_screen.dart`).
- **Sub-Phase D · Bounded MCP Visual Import, Sync & Multi-MCP Docs**: Added `VisualUploadService.swift` (<= 50 MB total, <= 64 KB chunks, max 4 concurrent sessions, 15 min TTL, atomic validation before commit), MCP right `21` (`Import & sync generated visual clips`, default-off in `ask`), 11 visual tools (`begin_visual_upload`, `append_visual_chunk`, `commit_visual_upload`, `abort_visual_upload`, `import_visual_clip`, `list_visual_clips`, `place_visual_clip`, `update_visual_clip`, `remove_visual_clip`, `propose_visual_plan`, `get_sync_preview`), regenerated `MCP_TOOLS.md`, updated `MCP_EXAMPLES.md`, and added [docs/phase_9/multi_mcp_workflow.md](phase_9/multi_mcp_workflow.md).
- **QA Audit & Fixes**: Fixed live-preview script loss (`C1` via `updatePreviewScript`), Android `recordingMode`/`script` JSON parity (`H1`), upload/staged cleanup on close/stop/error (`H2`), `EditComposition` adjacent slice clamping on non-integer FPS (`H3`), `timelineSpan <= sourceSpan` check (`H4`), Dart↔Swift `VisualClip` validation parity (`H5`), `TimelineView` `ValueKey`/z-order/`e.blocked` guard (`H6`), split/PiP gap framing (`M1`), `commitVisualUpload` project ownership check (`M2`), partial transcript range metadata (`M3`), `set_project_script` `maxLength: 40000` (`M4`), `SwitchListTile` `Material` ancestor in `lib/features/silence/panel.dart` (`M7`), `undoProjectScript` error safety (`M8`), cache schema version tag (`L1`), camera-only `VideoWriter` error text (`L3`), `StudioScreen._setCaptureMode` error/`mounted` guard (`L4`), timeline min-width clamp (`L5`), and `placed` flag in `list_visual_clips` (`L7`).
- **Pending manual acceptance on Mac**: Live camera-only take + live teleprompter editing during preview, on-device `SFSpeechRecognizer` permission & transcription on real narration, external video-gen MCP → RECedit chunked upload + `propose_visual_plan` + `get_sync_preview` + QuickTime MP4 inspection, and Web/Android hardware checks.

## Phase 10 · Multi-Clip Projects, Asset Pool & AI Clip Prompt Workflow

See [docs/phase_10/README.md](phase_10/README.md) and regenerated [MCP_TOOLS.md](../MCP_TOOLS.md) (190 tools).

- **Branch**: `feat/phase-10-multi-clip-projects`.
- **Schema v2 & Migration**: Added `ProjectAsset`, `TimelineClip`, and `ClipGroup` models with deterministic JS/Web-safe UUIDs, lossless v0/v1 → v2 migration (`Backups/v1-before-v2.json`), strict path allowlisting under `Media/`, and `validateV2State` parity across Swift and Dart (`lib/features/editor/edit_model.dart`, `macos/Runner/Media/Editing/Project.swift`, `ProjectStorageService.swift`).
- **Multi-Clip Timeline & Asset Pool**: Added empty project containers, reusable `assets[]`, non-overlapping same-track clips (`main`, `screen`, `camera`, `overlay`, `audio`), linked clip grouping, non-destructive clip removal (asset preserved), asset deletion protection (`usedCount > 0`), and `PlatformCapabilities.supportsMultiClipProjects` gating (live on macOS, schema passthrough on Android/Web).
- **MCP Right `22` & 15 New Tools**:
  - Appended Right `22` (`'Manage project assets, clips & groups'`) to `rights` in `lib/features/mcp/integration.dart` (default-OFF in `ask` mode; rights `0..21` unchanged).
  - Read tools (Right `0` only, raw host paths stripped): `list_project_assets`, `get_clip_details`, `list_timeline_clips`, `list_clip_groups`.
  - Asset tools (Right `22`): `create_ai_placeholder` (`previewOnly: true` default), `commit_asset_upload` (enforces `activeUploads` ownership, supports atomic `replaceClipId`, strips raw host paths, syncs active editor).
  - `begin_visual_upload`, `append_visual_chunk`, and `abort_visual_upload` now accept Right `21` or Right `22`.
  - Edit tools (all bounded, schema-validated, revision-guarded, single-step undoable, `previewOnly: true` default requiring Right `2` for preview and `2 + 22` to apply): `add_clip_to_timeline`, `move_clip`, `update_clip`, `split_clip`, `remove_clip`, `replace_clip_asset`, `group_clips`, `ungroup_clips`, `update_group`.
  - Updated `tool/document_mcp.dart`, regenerated `MCP_TOOLS.md` (190 tools), updated `buildConnectionPrompt` with concise Schema v2 guidance, and added `test/mcp_phase10_test.dart`.
- **Evaluator Audit & Fixes**: Resolved all 6 blocking findings + 2 polish items:
  - `EditorSession.swift`: moved `layoutChanged` and `audioMixChanged` computation before `project = next` so live master volume/mute `AVAudioMix` updates apply cleanly; removed `&& !hasV2Fields` so flattened-movie layout changes are unconditionally rejected on v2 payloads.
  - `ProjectBridge.swift` & `lib/features/mcp/plans.dart`: flushed pending debounced editor edits (`editor.flush()` / `await e.flush()`) before disk-backed asset mutations (`createAiPlaceholder`, `importAsset`, `commitAssetUpload`, `deleteAsset`, `finalizeRecordedAsset`).
  - `ProjectStorageService.swift`: protected single-asset v2 projects from `save(_:edit:)` overwriting custom clip labels/mutes/trims/groups (only re-projecting on legacy `version < 2`, empty assets+clips, or unmodified legacy projection).
  - `lib/features/editor/editor_controller.dart`: `duration` now returns `currentClips.isEmpty ? 0 : timelineDurationOf(currentClips)` for v2 multi-clip projects instead of pinning to stale `edit['ranges']`.
  - `lib/features/editor/assets_panel.dart` & `MovieExport.swift`: AI placeholder dialog strictly rejects `< 0.5s` durations instead of clamping; replaced `Thread.sleep` in async export gap back-pressure loop with `try await Task.sleep(nanoseconds: 2_000_000)`.
  - Fixed all 3 responsive `RenderFlex` overflows (`studio_screen.dart`, `assets_panel.dart`, `editor_screen.dart`).
- **Executed final checks (all exit 0)**:
  - `fvm dart run pigeon --input pigeons/recorder.dart` → exit `0`.
  - `fvm dart run tool/document_mcp.dart` → exit `0`, regenerated `MCP_TOOLS.md` (**190 tools**; all examples passed `validate`).
  - `fvm flutter analyze` → exit `0`, **No issues found!**
  - `fvm flutter test` → exit `0`, **117/117 passed!**
  - `xcodebuild test -workspace macos/Runner.xcworkspace -scheme Runner -configuration Debug -destination 'platform=macOS,arch=arm64' -parallel-testing-enabled NO` → exit `0` (`** TEST SUCCEEDED **`), **28/28 passed** (`6/6` XCTest in `SchemaV2Tests` + `22/22` Swift Testing in `RunnerTests`).
  - `fvm flutter build macos --debug` → exit `0` (`build/macos/Build/Products/Debug/RECedit.app`).
  - `fvm flutter build macos` → exit `0` (`build/macos/Build/Products/Release/RECedit.app`, 54.3MB).
- **Pending manual acceptance on Mac**: Create an empty project container, record multiple takes into its asset pool, create an `ai_placeholder`, copy the AI prompt (verifying clipboard-clear warning for optional Bearer token), upload a real MP4 via MCP `begin_visual_upload` → `append_visual_chunk` → `commit_asset_upload` with `replaceClipId`, group/split/move clips with single-step undo, verify `Backups/v1-before-v2.json` on a legacy v1 project, and export & inspect the final MP4 in QuickTime Player.

### Phase 10 Follow-Up Editor & Asset Enhancements
- **Trackpad & Touchscreen Pinch-to-Zoom** (`lib/features/editor/timeline_view.dart`): Smooth focal-point zoom on both multi-clip (v2) and legacy (v1) timelines via macOS trackpad pinch (`PointerPanZoom*`, ignoring plain `scale == 1.0` horizontal pan), touchscreen two-finger pinch (`PointerDeviceKind.touch`, locking scroll physics only while pinching), `PointerScaleEvent`, and `Cmd`/`Ctrl` + scroll wheel, without bumping `e.token` during continuous pinch.
- **Discoverable Grouping & `Select` / `Done` Toggle** (`lib/features/editor/timeline_view.dart`, `lib/features/editor/panels.dart`): Always-visible **Group** button (opens `showGroupClipsDialog` checklist when `< 2` clips selected), right-click **Group with…**, and a **Select** toggle button that shows **Done** while active — clicking **Select** again cancels without grouping, while clicking **Done** groups 2+ selected clips in one undo step and exits.
- **Per-Clip Hide / Show Visibility** (`lib/features/editor/editor_controller.dart`, `timeline_view.dart`, `panels.dart`): Non-audio clips (`main`, `screen`, `camera`, `overlay`) expose **Hide / Show** in the toolbar, right-click menu, and `ClipInspector`, backed by `layerOverride.visible` (already honored by native `EditComposition`, `EditorSession`, `FrameSampler`, and `MovieExport`) with dimmed clip styling and `visibility_off` badge.
- **Timeline Frame Filmstrips & Per-Asset Waveforms** (`pigeons/recorder.dart`, `macos/Runner/Media/Editing/MediaCache.swift`, `ProjectBridge.swift`, `lib/features/editor/timeline_view.dart`): Added Pigeon `getAssetWaveform(projectId, assetId)` (regenerated Dart/Swift/Kotlin + Android/Web stubs) with concurrency-safe `readAudioPeaks` caching (`Cache/asset_peaks_<assetId>.json`), `ClipWavePainter` trimmed to `[sourceStartMs, sourceEndMs)` scaled by clip volume, and cached 500 ms-bucketed video frame filmstrips (`getAssetThumbnail`) inside non-placeholder clips.
- **Reusable `ColorPalettePicker` & Custom Spectrum Dialog** (`lib/features/editor/color_picker.dart`, `layout_controls.dart`, `panels.dart`): Removed inline Hex/RGB inputs everywhere in favor of direct swatches plus a final rainbow **Select custom color** button opening a dialog with a 2D HSV Saturation/Value spectrum, Hue slider, and live-synced Hex/RGB inputs.
- **Per-Clip Frame Positioning & Group Conflict Resolver** (`lib/features/editor/editor_controller.dart`, `editor_screen.dart`, `panels.dart`, `timeline_view.dart`): Added `effectivePreviewLayout` and `activeLayerClipFor` so `LayerCanvas` drag boxes and `LayoutControls` always match each clip's actual rendered `layerOverride` pixels; dragging/resizing/nudging updates only that clip's override. Added **Frame position** controls (`Edit on canvas`, `Apply to track`, `Reset`) in `ClipInspector`. Added `detectGroupFrameConflicts` + `showGroupFrameConflictDialog` (with proportional mini-canvas previews and *"Keep each clip's own position"* option) on same-track conflicts when grouping.
- **Native Asset Video Preview Player with Audio** (`pigeons/recorder.dart`, `macos/Runner/Media/Editing/EditorSession.swift`, `ProjectBridge.swift`, `lib/features/editor/assets_panel.dart`): Added `AssetPreviewSession` (`AVMutableComposition` + `AVMutableVideoComposition` respecting `preferredTransform` + `AVPlayerItemVideoOutput` → `PreviewTexture`) with Pigeon `openAssetPreview` / `assetPreviewCommand` / `assetPreviewStatus` / `closeAssetPreview`, 60 fps playback, real synchronized audio, Mute/Volume controls, responsive dialog height, and automatic editor pause/cleanup.
- **Static Image Assets** (`Project.swift`, `ProjectStorageService.swift`, `EditComposition.swift`, `MediaCache.swift`, `ProjectBridge.swift`, `edit_model.dart`, `editor_controller.dart`, `assets_panel.dart`, `timeline_view.dart`): Added `'image'` asset kind (`png`, `jpg`, `jpeg`, `webp` up to 100 MB, `ImageIO` orientation-aware dimension extraction), cached `CIImage` rendering in `MultiAssetFrameRenderer` (preview + export + image-only timelines), full-res `showAssetImagePreviewDialog` (`timeMs < 0` sentinel), and 5s default muted static timeline clips (`IMG` badge, stretchable up to 5 min).
- **Latest automated verification**:
  - `fvm dart run pigeon --input pigeons/recorder.dart` → exit `0`.
  - `fvm flutter analyze` → exit `0` (**No issues found!**).
  - `fvm flutter test` → exit `0`, **132/132 passed** *(run immediately before the 1-line `projectFolder` → `folder` Swift typo fix in `EditComposition.swift`)*.
  - `fvm flutter build macos --debug` → exit `0` (`build/macos/Build/Products/Debug/RECedit.app`).
  - *Not re-run after these follow-up enhancements*: `xcodebuild test` and release build (`fvm flutter build macos`).

### Phase 10 MCP & Editor Bug-Fix Pass
- **LayoutControls null-safe defaults** (`lib/features/editor/layout_controls.dart`, `test/editor_test.dart`): Fixed `_TypeError: type 'Null' is not a subtype of type 'bool'` in `LayoutControls.build.flag` when optional fields such as `'mirror'` are absent from older layouts or partial `layerOverride`s, and added null-safe defaults across `flag`, `numeric`, `color`, `fill`, `shape`, `resizeLayer`, and `moveLayer`.
- **Structured MCP errors** (`lib/features/mcp/server_io.dart`): Stopped swallowing `PlatformException`, `FileSystemException`, `StateError`, and `ArgumentError` behind the generic `"Operation failed..."` string. All MCP tool errors now return `error` (backward-compatible), `code`, `message`, `operation`, optional `reason`/`projectId`, `retryable`, and `suggestion`.
- **Unified Schema v1/v2 state resolver & persistence metadata** (`lib/features/editor/editor_controller.dart`, `lib/features/mcp/integration.dart`, `lib/features/mcp/control.dart`): Added `hasAudioTrack`, `activeAudioClips`, `canvasWidth`, `canvasHeight`, `activeTrackNames`, `lastSavedAt`, `isDirty`, and `persistenceState`. Updated `get_active_project`, `get_project_details`, `get_timeline`, `get_audio_*`, `get_current_layout`, and `save_project` to return accurate Schema v2 duration, active canvas dimensions, audio availability, retained/gap coverage, and `savedRevision`/`currentRevision`/`dirty`/`lastSavedAt`.
- **Schema v2 speech & silence analysis** (`lib/features/editor/analysis.dart`, `macos/Runner/Media/Editing/SpeechAnalysisService.swift`, `AudioAnalysisService.swift`, `ProjectBridge.swift`): Added `SpeechAnalysisService.resolvePrimaryAudioSource` and `_resolveAudioSourceSpans` so `analyze_speech` and `analyze_silence` resolve unmuted audio-bearing clips on Schema v2 projects instead of returning `No microphone audio`.
- **Canvas, presets, inspection & portrait export** (`lib/features/mcp/plans.dart`, `lib/features/editor/inspection.dart`, `lib/features/editor/edit_model.dart`, `lib/features/mcp/catalog.dart`, `lib/features/mcp/control.dart`): Allowed layout-only MCP commands independently of legacy timeline duration, added `Portrait Post (4:5)` and `Square Post (1:1)` presets, wired `assets`/`clips`/`groups` and effective clip duration into `Inspection` and `get_sync_preview`, and updated `set_export_configuration` to accept explicit `width` + `height` and portrait `height: 1920` with `YouTube Shorts`, `Instagram Reels`, and `Square (1:1)` presets.
- **Revision tracking & new MCP tools** (`lib/features/mcp/plans.dart`, `lib/features/mcp/catalog.dart`, `lib/features/mcp/tools.dart`, `MCP_TOOLS.md`): Incremented `revision` (and synced `saved`/`lastSavedAt`) on `create_ai_placeholder`, `commit_asset_upload`, and `setProjectScript`. Added `validate_timeline` and `batch_create_placeholders` (Phase 10+ count: **17 tools**, regenerated `MCP_TOOLS.md`).
- **Webcam `locked` toggle & flicker-free resize** (`lib/features/editor/editor_controller.dart`, `macos/Runner/Media/Editing/EditComposition.swift`, `EditorSession.swift`): Added `'locked'` (plus null-safe defaults) to `_layerStylesMatch` so unlocking aspect ratio updates the active camera clip's `layerOverride` instead of silently mutating only the default layout. Added `EditComposition.withUpdatedClipStyles` and `EditorSession.onlyClipStylesChanged` so interactive drag/resize updates `videoComposition` in place without rebuilding `AVPlayerItem`.
- **macOS TCC note (Speech Recognition)**: `NSSpeechRecognitionUsageDescription` is present in `macos/Runner/Info.plist` and the built `RECedit.app/Contents/Info.plist`. Launching via Android Studio (`Responsible Process: studio`) causes TCC to check the IDE's `Info.plist` and abort; launch `RECedit.app` directly (e.g. `open build/macos/Build/Products/Debug/RECedit.app`) to test on-device speech recognition.
- **Verified**: `fvm dart run tool/document_mcp.dart` (exit `0`), `fvm dart analyze lib/ test/` (`No issues found!`), `fvm flutter test test/mcp_test.dart test/mcp_phase10_test.dart test/speech_mcp_test.dart test/visual_mcp_test.dart test/editor_test.dart` (all passed), and `fvm flutter build macos --debug --no-pub` (exit `0`).


## Phase 11 · Asset Folders, Focused YouTube Project Metadata Panel & MCP Support

- **Orchestration**: Implemented using parallel specialist subagents (`data-and-pigeon-engineer`, `flutter-ui-engineer`, `mcp-engineer`), followed by an independent read-only `qa-code-reviewer` audit and targeted bug/security fixes.
- **Part 1 · Data Model, Pigeon & Native Storage**: Extended Schema v2 backward-compatibly with `assetFolders` (max 100, UUID, 1..128 UTF-8 byte names, cycle detection), `ProjectAsset.folderId`, and YouTube metadata (`description`, `tags`, `customThumbnailPath` confined to `Media/Thumbnails/`). Added 8 Pigeon methods (`updateProjectMetadata`, chunked thumbnail upload/commit/abort, `clearProjectThumbnail`, `getProjectThumbnailPath`, `exportProjectThumbnail`), Web stubs, native `CGImageSourceGetType` UTI/magic-byte validation, atomic saves with backups, and `EditorSession` metadata/thumbnail sync.
- **Part 2 · Assets Panel UI**: Added folder creation, nested breadcrumb navigation with drag-and-drop onto folder rows and breadcrumb segments, rename/delete (non-empty strategy dialog), "Move to folder…", and "Edit details…" while preserving global search, previews, recording/import actions, and drag-to-timeline.
- **Part 3 · Focused Project Tab UI**: Replaced the `Project` tab in `SourceBrowser` with the active project's 16:9 Thumbnail card (custom vs generated, Download, Reset to default), editable Title + Copy, multi-line Description + counter + Copy, and Tags chips (Enter/comma, case-insensitive deduplication) + Copy all. Removed track rows, layout presets, and project finder/list.
- **Part 4 · MCP Support**: Added 13 permission- and revision-checked tools (`list_asset_folders`, `create_asset_folder`, `update_asset_folder`, `delete_asset_folder`, `update_asset`, `delete_asset`, `update_project_metadata`, `begin_thumbnail_upload`, `append_thumbnail_chunk`, `commit_thumbnail_upload`, `abort_thumbnail_upload`, `set_project_thumbnail`, `clear_project_thumbnail`) with `previewOnly: true` defaults on mutations, clip-reference deletion guards, `details()`/`_sanitizeProjectAsset` extensions, and regenerated `MCP_TOOLS.md` (**205 tools**).
- **QA Review Fixes Applied**:
  - Fixed narrow-sidebar `RenderFlex` overflow (103 px) in `SourceBrowser` `Title`/`Description`/`Tags` header rows using `Wrap`.
  - Updated `projectV2.length` expectation in `test/mcp_phase10_test.dart` (`17` → `23`).
  - Added `e.thumbnailVersion++` in MCP `commit_thumbnail_upload`, `set_project_thumbnail`, and `clear_project_thumbnail` so the UI refreshes immediately.
  - Added `utf8.encode(nextDescription).length > maxDescriptionBytes` pre-check in MCP `handleProjectMetadata`.
  - Added `CGImageSourceGetType` UTI verification matching declared extension in `ProjectStorageService.validateThumbnailImage`.
- **Remaining QA Follow-ups (non-blocking)**: Reconcile native `EditorSession` revision/stored counter on direct metadata/thumbnail/asset mutations so `_poll()` doesn't briefly revert `saveLabel` to `"Saving…"`; consider staging/rollback for multi-asset `delete_unreferenced` folder deletion; add explicit symlink check on fallback generated `thumbnail.jpg` export.

### Phase 11 Follow-up Fixes & UI Polish
- **Voice slowdown & audio pipeline**: Anchored audio PTS monotonically from exact PCM sample count in `VideoWriter.swift` (with `writer.endSession(atSourceTime:)` including one video frame duration), and standardized `48000 Hz / 2 ch` 16-bit interleaved PCM in `CameraCaptureManager.swift`, `RecordingManager.swift`, and `MovieExport.swift`.
- **MCP audio decoding & waveform peaks**: Implemented Schema v2 composited timeline waveforms and fixed stereo sampling stride (`by: 7`) in `MediaCache.swift`; added v2 audio track fallback, readable `AVAssetReader` error reporting, and path-traversal/symlink checks in `AudioAnalysisService.swift` / `SpeechAnalysisService.swift`; surfaced real `PlatformException.message` errors in `analysis.dart`; added `EditorController.refreshWaveform()` and updated `get_audio_*` in `control.dart` to await waveform loading and compute stats on v2 projects.
- **Assets Grid/List view & uniform folder tiles**: Added Grid/List segmented toggle (default Grid) in `assets_panel.dart` with custom-painted folder silhouette tiles (`_FolderShapePainter`) at a uniform `126 px` height, responsive 1–6 column grid layout, and shared menus/drag-and-drop across root and nested folders.
- **Project tab polish**: Wrapped Thumbnail (`maxWidth: 440`, `Custom`/`Auto` badge), Title, Description, and Tags in dark studio section cards with overflow-safe `Wrap` headers.
- **Unified animated panel resize handles & inspector toggle**: Generalized `_ResizeHandle` across left (`Assets`/`Project`, expandable up to 70% of workspace width), right (`Inspector`/`Silence`, `240–620 px`), and bottom (`Timeline`) splitters with finite `LayoutBuilder`-driven hover/drag animations, double-tap toggle, accented toolbar inspector button, and a clickable `<` reopen tab when collapsed.

## GitHub Pages deployment

> The site layout changed later: see [Landing page in this repository](#landing-page-in-this-repository).

Push application changes to `master`. The Deploy Flutter web workflow reads
the SDK version from `.fvmrc`, builds a release for the Pages base path, and
commits the generated files to `web-build`. Actions deploys an archive of
that same commit to GitHub Pages. Treat `web-build` as generated output.
To retry a deployment, run the workflow manually on `master`.

## Web editor and MCP connection update

The web library supports creating multi-clip projects, importing media, recording
into a container, editing project metadata and managing custom thumbnails.
Flutter uses the web ProjectApi adapter. The browser stores source files through
the existing OPFS/IndexedDB storage layer. Preview and export resolve clips by
timeline position and source offset. Speech analysis uses local browser
recognition when the requested language pack is available. Its timestamps describe
the submitted audio spans.

Open **Connect an MCP client** in the editor toolbar or **MCP Integration** in
Settings. Expand **How to connect an MCP client** for the bridge installation,
site-specific launch command, pairing, HTTP or stdio setup, tool discovery and
troubleshooting. The bridge runs on the user's computer.

Executed checks include the standalone Dart bridge integration test and a
headless Chrome run that saved metadata, reopened an image clip and its custom
thumbnail, decoded an export to check its frame, duplicated the project, and
cleared the thumbnail. Manual checks include capture-device permissions,
speech recognition with a locally installed language pack, and pairing from
the deployed HTTPS origin in the user's browser.

Flutter analysis completed cleanly and all 147 Flutter tests passed with the
pinned SDK on PATH. Chrome decoded two distinct frames across an exported clip
boundary and recovered a non-silent audio signal from an AAC-source export.
Import reports an error if a movie contains an audio track its browser cannot
decode.

For a manual check on the Mac, create an empty browser project, import two
movies, place them consecutively, edit their metadata, close and reopen, then
export and check both sides of the cut and the audio. For MCP, pair the deployed
tab, refresh the desktop client's tools and request get_available_capabilities.

Review questions for this web increment:

1. Which clock maps a clip's timeline position to its source offset?
2. Which stores hold browser metadata and source bytes?
3. Which credential pairs a tab, and which authenticates an HTTP client?
4. How does the app decide whether speech recognition can stay on this device?
5. Which output codecs and media tracks did the test browser actually decode?

Native Swift, Pigeon interfaces, native threading and memory ownership are
unchanged in this web increment.

### Recorded take placement

Returning from Studio now registers the asset before releasing the editor lock
and placing its clips. Dropping a combined recording on Screen or Camera places
the linked screen, camera and available audio together. A regression test covers
a camera-only take followed by a combined take dropped on Screen, including
overlap resolution and undo. Existing timeline arrangements remain editable.

### Web take folders

Stopping a combined recording saves separate screen, camera and available
microphone media under `Media/Takes/<take-id>/`. The web recorder retains each
source's actual container and offset. The storage layer resolves nested and
legacy flat filenames. A library chosen in Settings receives the same take
folder under `Projects/<project-id>/`; a folder-write failure reports a warning
after saving the browser recording. The existing editor and exporters use the
saved track map. No native media APIs or project migrations are involved.

Chrome verification used two distinct synthetic video streams, a camera-only
take followed by a combined take, and a test directory handle. It checked both
source files in the selected library, read the duplicated project's camera
file, and decoded an exported frame showing the screen and the camera inset.
To check with hardware, choose a library folder, record Screen + Camera, stop,
then open both resulting video files individually.

### In-project sources, Home and per-clip framing

Home shows the owning web project. On older web libraries, missing Trash flags
default to false and stored capture records with a known parent are hidden from
the project list. New in-project capture metadata and source bytes stay under
the owning project. Opening an older web project with combined source mappings
restores its Screen and Webcam asset entries.

New combined takes create a folder in the Assets panel on web and Mac. The
primary asset links to the separate webcam asset by ID. Quick Start places the
first take on the timeline, and a new take recorded from the editor appends
after the previous one. Camera-only clips start full canvas; combined clips
start with tutorial framing. Each clip stores its own frame. Inspector and
dragged presets target the selection or active clip and scale their coordinates
to the shared output canvas.

On macOS the capture writer preserves the multitrack master. The storage actor
uses AVMutableComposition and AVAssetExportSession passthrough to stage the
screen (with microphone) and webcam MOVs, retaining track time offsets. Both
files are validated before publishing their directory. ProjectBridge registers
the folder and both source assets in the same metadata save.

Verification: Flutter regression suite, macOS debug build and Xcode native
tests. Chrome recorded synthetic camera-only and combined takes, checked the
Home count and folder contents, duplicated and reopened the project and decoded
the exported screen and webcam pixels. Physical device permissions and
appearance with the developer's camera are manual checks.

### Kept takes, web autosave, canvas resize and frame box

- **First take (web).** A recording made from Home stored only raw `sources`, so
  adding a second take left it out of the timeline. `adoptSources` in
  `web/framecast_media.js` now gives it assets, a folder (screen + camera) and
  clips when the project opens, honouring existing cuts, and sets
  `sourcesAdopted`. Source files stay unchanged. A project that already lost its
  first take gets it back in Assets; its timeline is left alone. macOS already
  did this through `migrateToV2`.
- **Autosave (web).** `updateEdit` saves 450 ms after the last edit, like
  `EditorSession.swift`. Hiding, closing or leaving the page saves at once, and
  the browser asks before unloading with unsaved edits. Failures reach the
  editor through `saveError`.
- **Canvas resize (all platforms).** `updateCanvas` and `replaceLayout` in
  `edit_model.dart` scale every clip's `layerOverride` with the canvas in one
  undo step. The editor and MCP layout commands share them.
- **Frame box (all platforms).** `activeLayerClipFor` accepts only a clip under
  the playhead. Selecting or placing a clip elsewhere moves a parked playhead to
  it; drags and context menus do not. Tracks with no picture show no box.
- **Emptied projects.** Deleting every clip and asset leaves an empty timeline.
  Before, `isMultiClipProject` turned false and the editor drew the original
  recording from `edit.ranges`. Projects stay empty when reopened on web and
  Mac, also when only the clips were deleted. The Mac model now saves the same
  `sourcesAdopted` marker as web, and infers it for older files that still hold
  assets or clips. The original movie is kept on disk. A Mac project emptied
  before this change has no marker, so it opens as its recording until it is
  emptied again.
- The web preview also loads the first frame eagerly, so it is no longer black
  at 0:00.

Executed: `node --test test/web/framecast_media_test.mjs` (10 passed), `fvm flutter
analyze` (no issues), `fvm flutter test` (153 passed), `xcodebuild test`
(succeeded), web release build. In headless Chrome with synthetic devices: Home
recording, second take, 9:16, refresh, reselect, and an MP4 export decoded for
picture and sound. Manual: the same flow on the Mac app with a real camera and
screen, and on web with real devices.

## Library navigation and Settings page

- The sidebar has three destinations: All Recordings, Trash and Settings. Recent
  (12 last modified) and Favorites are filters of All Recordings.
- Settings is one responsive page with General, Recording, Export, Layout presets,
  Storage, MCP integration and About: a side list when wide, chips when narrow.
  The editor's Settings button opens the same page.
- MCP integration has step-by-step setup with live progress, per-app
  configuration (Claude Code, Cursor, VS Code, other) and troubleshooting.
- Checks: `fvm flutter analyze` (no issues), `fvm flutter test` (159 passed), web
  release build, and screenshots in headless Chrome at 1440 and 390 wide. Not
  checked in the Mac app, and no real AI app was connected with the new snippets.

## Landing page in this repository

- **One repository.** The Next.js landing page moved from the separate
  `rec-edit-webpage` repository, which will be deleted, into `landing/`. The page
  and the app now change, build and release together.
- **Why a real HTML page.** Flutter web draws the app on a canvas, which gives
  search engines little text to read. The landing page is a static HTML export, so
  its text, metadata and links can be read directly. It links to the app instead
  of showing it in an iframe: an iframe adds nothing for search and complicates
  camera, microphone and screen permissions.
- **Layout.** The landing page is at `/rec-edit/` and the Flutter app at
  `/rec-edit/app/`. One workflow (`.github/workflows/pages.yml`) builds both on a
  push to `master` and publishes them through `web-build`.
- **Configuration.** `PAGES_BASE_PATH` is the path prefix (`/rec-edit`, empty at a
  domain root) and `SITE_URL` is the full public URL. The workflow takes
  both from the GitHub Pages configuration.
- **Page changes.** Start recording buttons, search and social metadata, a social
  image, sitemap, robots file, JSON-LD, and a compressed editor screenshot.
- **Robots file.** Crawlers read `robots.txt` only at a domain root, so it has no
  effect at `/rec-edit/` and starts to work with a custom domain.
- **Recordings.** Browsers store recordings per origin, not per path. Moving the
  app to `/app/` keeps them. A custom domain is a new origin and will not show
  them, so users must export before that move.

Landing page work: clean `npm ci` and static builds for `/rec-edit` and an empty base,
the publish steps against a throwaway local repository, and a Flutter web release
build. The assembled site ran locally at `/rec-edit/`: Start recording opened the app
at `/rec-edit/app/` with no failed requests. Not run: Flutter, web engine and Mac
test suites (no app code changed), a real recording, and the GitHub workflow.

Released on 2026-12-29. On the live site the landing page and app load without failed
requests, and Start recording opens the app. A real recording there is not tested.

## Web MP4 export above 720p

- The web engine asked for H.264 level 3.1 (`avc1.42001f`) at every size, so
  browsers refused 1080p and export fell back to WebM. `h264Config` now picks the
  lowest level that fits the size, frame rate and bitrate, tries High, Main, then
  Baseline, and returns the one config used for both the check and the encoder.
- MP4 capability is probed with the default export (1080p, 30 fps, 14 Mbps).
  WebM is still used, and named WebM, when no H.264 config is supported.
- `framecast_mp4.js` needed no change: `avcC` is copied from the encoder's own
  decoder config, now covered by a test.

Executed: `node --test test/web/framecast_media_test.mjs` (22 passed). Real exports
in headless Chrome on a Mac from generated screen, camera and tone files: 720p,
1080p landscape, portrait and 60 fps, 4K at 30 and 60 fps. Each played to the end in
Chrome and decoded in ffmpeg with sound. Not checked: other browsers, Windows,
Linux, and the export dialog itself.

## Inter font and cream light theme

- The app (`assets/fonts/Inter.ttf`, SIL OFL, licence beside it) and the landing
  page (`next/font/google`, served from the site) both use Inter. Flutter web
  cannot draw with the system font, so bundling is what makes the builds match.
  Component text styles in `desktop.dart` name the family again, because they
  replace the default style.
- Landing heading letter spacing went from -0.075em to -0.05em; Inter's letters
  collided at the old value.
- Light theme changed backgrounds only (paper `#fffaf3` and warm surface shades).
  The blue accent, text and borders are unchanged, as is dark mode.
- Monospace labels and timecodes keep their monospace fonts.
- The light selected color (`secondaryContainer`) is sand `#f3dfca`; the blue
  tint clashed with cream.
- Empty library and asset panel states show `BrandMark`, hidden from screen
  readers, in place of the generic icon.

Executed: `flutter analyze`, `flutter test` (159 passed), `flutter build web`,
`npm run build` in `landing/`, and both viewed in light mode.

## Landing page formats and MCP categories

- New formats section (tutorials, full-length, reels and shorts, social posts) drawn
  from the built-in layout sizes, with platform logos there and as floating bubbles in the
  hero artwork. TikTok and Vimeo are left out on request.
- The MCP section explains the protocol in plain language and groups all 205 tools
  into 11 categories in `landing/app/toolCategories.mjs`. The landing build stops if
  a tool in `tools.json` has no category.

Executed: `npm run build` in `landing/`; the built page viewed at 1280 px light and
375 px dark, with category selection and search. Merged and
deployed; the live landing page and app both load without console errors.

## Dynamic tracks and preset templates (schema v3)

Phases 1 and 2 of [TIMELINE_PROMPT.md](TIMELINE_PROMPT.md).

- `project.version` is 3. `tracks` lists tracks top to bottom; index 0 is the front of
  the picture and video tracks come before audio tracks. A clip has `trackId` and
  `sourceRole`; `track` and `zIndex` are gone. `edit.tracks` and every undo step hold
  their own copy, so undo restores the order.
- A clip's frame is its own frame, else its track's, else the full canvas. Hiding a
  track affects the picture only and muting the sound only. Solo on a video track
  affects the picture only; solo on an audio track silences every other track.
- The timeline has reorder (drag, menu, Alt+Up/Down), rename, hide, mute, solo, lock,
  height, duplicate, add and delete. A locked track also stops moves of clips linked
  to it. The limit is 50 tracks.
- A layout preset is a template. It matches tracks by role, adds missing ones and sets
  frames. It never removes, moves or restacks clips. With clips present, changing the
  canvas or replacing frames set by hand is a separate, unticked choice.
- Migration writes the old project once before upgrading: `Backups/v2-before-v3.json`
  on Mac, the `backups` store under `<id>:v2-before-v3` on web. An older app refuses
  to open a v3 project. The web migration keeps the look web had, which differed from
  the Mac (web ignored `zIndex` between lanes and drew overlays on the full canvas).
- MCP has `list_tracks`, `add_track`, `update_track`, `reorder_track` and
  `delete_track` (210 tools). `apply_layout_preset` now keeps the canvas of a timeline
  with clips unless `changeCanvas` is true. `zIndex` is refused with a pointer to
  `reorder_track`.
- The default timeline panel is 290 px high, enough for three tracks.
- Web playback no longer restarts a seek that is still running, which kept slow
  layers black.

Known limits:

- An old Mac project whose legacy overlay covers the camera may change which of the two
  is in front after its first edit. Seen by reading the code, not reproduced.
- Web playback uses one media element per clip. Twenty full layers at once were too
  slow to play in the test browser; three at once among 200 clips were fine.
- `select_timeline_track` still takes the old layer names.
- A preset's background is applied only together with its canvas size.
- Range cuts (silence removal, and in/out cuts with no clip selected) change
  `edit.ranges` but not the clips, on Mac and web, so a timeline with clips does not
  show them. This was so before tracks.
- A v2 project whose clips would migrate to more than 50 tracks does not open; its file
  is left as it was.
- On web, restoring an MCP snapshot from before tracks uses the Mac order and frames.

One reviewer read the whole change. Fixed from it: Mac preview and export after
reopening ignored cuts held only in `edit.ranges`; Fit/Fill did nothing on a clip with
its own frame; "Export selection" stopped at the end of the first recording; a preset
on an empty timeline removed locked tracks; MCP layout commands did not reach track
frames before there were clips. Also fixed, older than this change: Mac export could
crash after a gap, because it added a frame while the encoder was not ready.

Executed: `flutter analyze`; `flutter test` (251 passed); web engine tests (22 and 25);
bridge test; Mac suite (11 and 27), with the gap export repeated 15 times. In a real
browser: a v2 project upgraded with the same picture, reorder, undo, redo, hide, the
Reels preset with and without clips, playback with 20 tracks and 200 clips, and a
selected export whose frame matched the preview. Not checked by hand: the Mac app,
Android, touch and trackpad gestures, a live MCP client, sound by ear. Merged to `master`
and released on web; the live app serves this engine.

## December 2026: app icon and first download release

All app icons and favicons now come from `tool/make_icons.swift`: the wordmark's orange
circle with REC at its original size and position (low and right). macOS uses a dark
rounded tile; Android has an adaptive icon. v1.0.0 is the first GitHub release. The Mac
app is ad-hoc signed and not notarized (no Developer ID certificate). The APK is signed
with the debug keystore of the build machine, so updates need the same key.

## December 2026: free clip dragging

Dragging a clip in the timeline used to look stuck. The lanes always fitted the video
length, so a clip dragged past the end rescaled the timeline under the pointer, and any
position touching another clip was refused.

- The scale is fixed during a drag (moves and trims) and the lanes grow to the right.
  Holding the pointer at an edge scrolls. After the drop the scale is kept.
- `moveClipsPast` in `edit_model.dart` places the clip. Clips in the way slide aside by
  as little as possible and change sides once their middle is passed. Linked clips
  shift together. A clip linked to a locked track is never pushed, but can be passed.
- A move is only shown while dragging and is stored on drop, as one undo step.

Executed: `flutter analyze`; `flutter test` (251 existing tests passed, and the 11 in
`test/clip_move_test.dart`). In the web app, with two imported videos: a drag past the
end made the video longer, a clip pushed its neighbour aside, and both places were kept
after a reload. Not checked by hand: the Mac app, touch. Merged to `master`.

## December 2026: light theme surfaces

In light, the page and the panels were the same color (1.00:1) and cards were a slightly
darker cream (1.10:1), so they blended. The light roles in `desktop.dart` now follow the
order of the dark theme, darkest at the back:

| Role | Use | Before | Now |
| --- | --- | --- | --- |
| `surfaceContainerLowest` | page, wells | `#fffaf3` | `#f1e6d7` |
| `surface` | sidebar, panels, dialogs | `#fffaf3` | `#fbf6ee` |
| `surfaceContainer` | cards, fields | `#faeee1` | `#ffffff` |
| `surfaceContainerHigh` | badges, thumbnails, hover | `#f5e4d4` | `#f0e2d0` |
| `surfaceBright` | menus, selected segment | seeded | `#ffffff` |
| `secondaryContainer` | selected | `#f3dfca` | `#efd5b8` |
| `outlineVariant` | card border | `#cdd3dd` | `#d2c1ab` |
| `outline` | border of fields, outlined buttons, switches | `#8792a3` | `#83786b` |

Contrast now: panel on page 1.15, card on page 1.23, card on panel 1.08 plus a border of
1.6 to 1.8. Control borders are at least 3.4:1 (fields were 1.3 to 1.5). Main, secondary,
blue and error text are at least 4.5:1 on page, panel, card and tint. Blue on the selected
color is 4.2:1, so it is used for icons only.

The model is a lighter surface on a darker page (Apple grouped backgrounds, Atlassian
sunken and raised surfaces) with a border, and WCAG 2.2 1.4.11 for control edges. Material 3
puts darker containers on a light page, which is what blended here.

Widgets that changed role: selected segments and the New Project options use
`surfaceBright`; labels over thumbnails use `mediaBadge`; some fields and dropdowns use
`outline`; the play button and the clip badge text are dark in both themes. In light, slider
thumbs are blue because white would vanish on a white card.

Bright status colors were below 2:1 as text on light surfaces. `ColorScheme.legible(color)`
darkens a color in light until it reaches 4.5:1 and returns it unchanged in dark. Green and
yellow text and icons, `StatusPill`, and asset and clip badges use it. Fills, track colors,
waveforms and icons drawn over video or clips keep the bright color.

Known limit: red text drawn directly with `recordRed` (such as "Remove group from
timeline") is about 3:1 in light. The landing page keeps its lighter cream.

Executed: `flutter analyze`; `flutter test` (255 passed); 16 screens rendered in a widget
test before and after: dark is byte-identical; the web build's home page in a browser. Not
checked by hand: the Mac app, Android. Merged to `master`.

## December 2026: compact Assets panel

The controls above the assets took about 330 px and hid the files. They are now one row:
an Add menu (import, record, AI clip slot, new folder), the filter with the asset count
in its tooltip, and one button that switches between grid and list. The Assets and
Project tabs replace the title bar. The empty panel keeps its large buttons.

On the home screen, the search field, sort menu and icon buttons are all 40 px high with
the same fill. The sort menu opens below its button and ticks the current order.

Executed: `flutter analyze`; `flutter test` (268 passed); both screens in the web app.

The red New Recording button was removed from the editor's top bar. Recording still
starts from the home screen and from the Assets panel's Add menu.

## December 2026: MCP bridge download

Web users no longer clone the repository. `tool/package_mcp_bridge.sh` zips the bridge
(entry point, server, pubspec, README, licence), and it is attached to the GitHub release
`mcp-bridge-v1.0.0`. The tag is separate and not marked latest, so "latest release" stays
the app. Settings → MCP integration has a Download button and the unpack and run
commands; on Android the button copies the link. To ship a new bridge, raise the version
in its `pubspec.yaml` and `bridgeVersion` together (a test checks this), package, and
publish a new release.

Executed: `flutter analyze`; `flutter test`; the bridge test; and the zip unpacked in an
empty folder, run with Dart 3.12.2, paired with the local web app and queried over HTTP.
Not checked: Windows, Linux, and pairing from the public https site.

## December 2026: editor smoothness

Profiling the Mac app with generated projects showed that every read of `e.clips`,
`e.tracks` or `e.assets` copied the list through JSON, 300 to 370 times per rebuild with
300 clips. Playback rebuilt the whole editor ten times a second, and trimming rebuilt the
native timeline without pause. Rust and Go were considered and rejected: the media work is
already native, and FFI does not run on web.

- `ItemCache` (`edit_model.dart`) keeps one read-only copy of each list until the edit holds
  another list object. Commands take `copyItems(...)`. A missed mutation throws instead of
  damaging undo. `clone` copies directly instead of through JSON.
- `EditorController.playhead` carries the position. A poll notifies the controller only when
  something else changed or other clips came under the playhead. `PlayheadNeedle`
  (`playhead.dart`) estimates the position for each frame between polls.
- During a drag, edits go to the engine about five times a second. The last one is always sent.
- Mac: `EditAssetCache` keeps track details, segments use a binary search, image files are
  checked once per build, and the sound mix is prepared off the main thread.

Median time to build a frame, profile build, MacBook Air M5, before and after:

| | 20 clips | 100 clips | 300 clips |
| --- | --- | --- | --- |
| Playing | 20 → 1.5 ms | 25 → 1.3 ms | 38 → 1.1 ms |
| Dragging the playhead | 5.6 → 4.7 ms | 15 → 4.3 ms | 35 → 5.7 ms |
| Trimming | not measured | 12 → 3.9 ms | 29 → 3.9 ms |

A native update while trimming went from 43 to 5 ms (median, 300 clips), with 16 updates
instead of 102 for the same drag.

Known limits: a change of master volume without a rebuild still computes the mix on the main
thread (about 13 ms with 300 clips). More than 24 media files on one timeline can reload
track details on every build. A metadata or script edit made while the native timeline is
rebuilding can be overwritten; this is older than this change and was found by reading.

Executed: `flutter analyze`; `flutter test` (288 passed); the Mac tests (41 passed); the
measurements above; a web release build. Not checked: playback feel by hand, web and Android
frame times.

## December 2026: faster web engine, and FrameCast becomes RECedit

Measured in Chrome 159 on a MacBook Air M5 with generated 1080p and 720p recordings. Seeking a
`<video>` for every frame took about 95% of an export.

| | Before | After |
| --- | --- | --- |
| Export 8 s, two WebM videos | 9.7 s | 1.1 s |
| Export 10 s, cut into 100 parts | 17.2 s | 1.4 s |
| Export 8 s, one H.264 MP4 | 3.5 s | 1.1 s |
| Open a project cut into 100 parts | 1.8 s | 0.01 s |

- `web/recedit_frames.js` indexes the file and decodes it in order. Clips cut from one file
  continue on the same decoder. A format it does not fully understand, or a damaged file,
  goes back to seeking. All 180 frames checked matched the file's timestamps; seeking had
  often shown the frame before. Colours match within one level: the colour data in the WebM
  header must be passed to the decoder.
- Clips from one file on one track share one `<video>` element (`elementKeys`).
- Export yields with `MessageChannel`, which a background tab does not slow down, and waits
  for the encoder when it falls behind.
- Silence detection needed no change: one hour of sound takes 0.18 s after decoding.

The old name FrameCast is gone from file names, the JavaScript API (`recedit`), channels and
the MCP bridge (now 1.1.0). Entries above keep the names of their time. Saved data:

- Mac: `AppFolder` moves `Application Support/FrameCast` to `RECedit` once. If both exist it
  adds what is missing and never replaces a project. An older build then no longer sees the
  moved projects. The trash is `.RECeditTrash`; `.FrameCastTrash` is still read. The Keychain
  item is renamed. Mac tests now use a temporary folder instead of the user's library.
- Android: the project folder is renamed and the preferences are copied.
- Web: the IndexedDB database and OPFS folder keep their old, hidden names. A browser cannot
  rename them, and copying every recording could run out of space.
- Still accepted: `framecast-portable-project` files, `FRAMECAST_TOKEN` and `FRAMECAST_PORT`,
  and the `x-framecast-session` header.

Executed: `flutter analyze`; `flutter test` (288 passed); web tests (53 passed); Mac tests
(42 passed); the bridge test; Android Kotlin compile; a web release build opened in Chrome.
Checked by hand on 30 December 2026 with a debug build and a real Mac library (6 projects, 3 in
Trash, 1,176 files): the first start moved `FrameCast` to `RECedit` with every file identical by
SHA-256. All 6 projects opened and showed the right picture after a seek, and one was played.
Afterwards only new thumbnail and waveform cache files differed from the backup.
Not checked: the move of a real library on Android, the Keychain rename, Safari,
Firefox and Edge, and an export in a hidden tab.

Released on 30 December 2026: merged to `master`, live on the web, and the bridge published as
`mcp-bridge-v1.1.0`. The `v1.0.0` Mac and Android downloads were not rebuilt.

## December 2026: phone camera connection test

Research and a throwaway test only; no product code changed. A Galaxy Tab A9 (Android 14)
and a Motorola Edge 60 Pro (Android 17) sent fake 8 Mbps video to the Mac over TCP, and to
Chrome 159 on an HTTPS page over WebSocket. Both work on shared Wi-Fi and with the phone as
the hotspot. On Android 17 an app targeting API 37 needs `ACCESS_LOCAL_NETWORK`, hotspot
included. Results, design and phases are in [PHONE_CAMERA_PLAN.md](PHONE_CAMERA_PLAN.md).
Not checked: real camera video, a home router, guest Wi-Fi, Windows and other browsers.

## December 2026: phone camera, phase 1

Merged to `master` and released in v1.1.0 (web, Mac and Android). An Android phone running RECedit can be the
camera of the Mac app: **Use phone as camera** in Media setup shows a code, **Use as webcam** on
the phone scans it, and the live picture appears in the preview.

- Messages: `PhoneLinkProtocol.swift` and `PhoneLinkProtocol.kt`, checked by the shared cases in
  `test/fixtures/phone_link_v1.json`. AES-256-GCM, with keys derived from the code and a random
  value from each side.
- Mac: `PhoneLink` opens a random port while a code is shown, accepts one phone and closes the
  port. `PhoneCameraSource` decodes with VideoToolbox, turns the picture upright and feeds
  `FrameSynchronizer.video`. Frames get laptop time from the clock measured by pings.
- Phone: `PhoneWebcam` uses one Camera2 session, first for scanning and then for the H.264
  encoder (720p, 30 fps, 4 Mbps). `PhoneLinkClient` drops video that waits more than 250 ms and
  continues from a full picture. `WebcamForegroundService` keeps it running with the screen off
  and has a Stop button in its notification.
- New libraries: `qr` (Dart) and ZXing core 3.6.0 (Android).

Two system rules cost time and are easy to break again:

- **macOS 26.4:** in a sandboxed app without `network.client`, a listener with IPv6 on gets
  connections from the Mac itself but not from other devices, with no error. IPv4 only works.
- **Android 17:** an app that targets 36 gets local network access by itself, but declaring
  `ACCESS_LOCAL_NETWORK` in the manifest makes Android wait for permission and block the link.
  Removing it later does not repair a phone that had the wrong build.

Checked by hand on 30 December 2026 with a Motorola Edge 60 Pro as the Mac's hotspot: the code
was read at an angle, the link was up within half a second of starting the scan, and the picture
was upright and live. The port closed after pairing, an unused code expired, and about 4 Mbit/s
kept arriving with the phone's screen off.
A 14.8-second test take had all 443 camera frames with no gap over 33 ms. Its first frame is
black, as in every earlier Mac recording, also with local cameras; that bug is older.
Automatic: `flutter analyze`; `flutter test` (296 passed); Mac tests (49 passed); the 6 new
Android unit tests.

The same day with a Galaxy Tab A9 (Android 14), tablet and Mac on the same Wi-Fi (the
Motorola's hotspot): live and upright, a steady 4 Mbit/s with the screen on and off, and a
new connection to the port was refused. A 15.8-second take had 475 frames and no gap over
33 ms. Stop on the tablet and Disconnect on the Mac both ended the link. Two problems found
and fixed:

- The first scan took 11 seconds. The code is now 300 px with low error correction (41
  squares wide instead of 45) and scanning uses `CONTINUOUS_PICTURE` focus. The next two
  scans took about a second.
- The new button left no room for the library title on a tablet held upright. On Android
  narrower than 1040, Import and Use as webcam are icons; below 720, New Project is too.

Not checked: a home router, a second real phone scanning the same code, turning the phone,
the notification's Stop button, and delay. Recording with it is phase 2.

## December 2026: phone camera, phases 2 and 3, and camera switching

Merged to `master` and released in v1.1.0 (web, Mac and Android).

**Recording on the Mac (phase 2).** The camera track of a phone is written half a second behind
the screen and sound, each picture at its capture time. After a drop the last picture stays, the
recording goes on, and the same phone may return for two minutes without a new scan. The bitrate
falls 4, 2, 1 Mbps on weak Wi-Fi and rises slowly.

**Switching cameras.** The phone has a button at the top right; the laptop has one in Media setup
and in the studio, also while recording. The encoder and link stay; only the camera changes.

**Web app (phase 3).** A web page cannot accept connections, so the phone does: `BrowserListener`
in `PhoneLinkBrowser.kt` opens the port in the code and answers to its one-time `.local` name.
`recedit_phone_worker.js` connects, decrypts and decodes in a worker and fills a video track;
`recedit_phone.js` gives that track to `recedit_media.js` as the normal `camera` stream. While
recording, pictures leave 500 ms after capture and the camera's recorder starts and stops 500 ms
late, so the saved offset is right. Where it cannot work, Media setup shows the reason.

Problems found on real devices and fixed:

- Stopping webcam mode just after it started crashed the phone app: Android requires a started
  foreground service to show its notification before it stops.
- For a moment after a switch the picture was upside down. The encoder still held pictures of the
  old camera; each picture now keeps the angle of the camera that took it.
- After a Wi-Fi drop Chrome could not find the phone: it had looked for networks once, while its
  Wi-Fi was still off. It now looks every second.
- On the Mac, a phone's camera track could end up to half a second early: its last pictures are
  written in one burst on Stop, and those a busy encoder refused were lost. It now waits for them.

Checked by hand on 30 December 2026, Galaxy Tab A9 on the Motorola's hotspot:

- Mac: pictures arrive 154 ms after capture (99% within 387 ms). A 302-second camera and sound
  recording had no gap over 65 ms. The link came back 0.9 s after a 10-second Wi-Fi cut.
- Chrome 159, release build on a local HTTPS page that Chrome treated as public: connected 3 to 7
  seconds after the code appeared; the local network question appeared and Allow worked. Ten of
  twelve screen flashes could be read in the camera file, each within about 50 ms of its real
  time. Screen, camera and sound ended together in recordings of 30 to 130 seconds, partly in a
  hidden tab. After a 5-second Wi-Fi cut the tablet needed 14 s to rejoin Wi-Fi and was linked
  about 5 s later. The screen was a drawn test picture and the sound Chrome's test microphone.

Not checked: lips against voice with a clap, ten minutes, the live site, Chrome with the phone as
hotspot, Edge, Windows, a home router, a real shared screen together with the phone in Chrome,
and the switching fix with the Mac app (same phone code as for Chrome).

Automatic: `flutter analyze`; `flutter test` (298 passed); Mac tests (51 passed); web tests (61
passed, 8 new); Android unit tests.

## Landing page redesign (30 December 2026)

Merged and published on 30 December 2026 (PR 5). Same cream, orange and large type, now built around
real screenshots of the Mac app in its dark theme (`landing/public/shots/`, 1.3 MB in all,
loaded as they come into view).

- Full-width hero with the editor, a six-step tour with close-ups (`StudioTour.jsx`, replaces
  `StudioStage.jsx`), and feature tiles cut from the same screenshots.
- New sections: phone camera, downloads (browser, Mac, Android) and questions. The page no longer
  says the Mac app must be built from source.
- The version and download links come from `release` in `landing/app/site.mjs`.
- New social image. The style sheet was rewritten in sections.

Checked: the static build with the `/rec-edit` base path, every local file and anchor, both
download links, and the page in Chromium at 375, 768 and 1440 px, light at each and dark at 1440.
Not checked: Safari, Firefox, a real phone. The teleprompter has no screenshot.

Later the same day: below 1000 px the video formats are one row to swipe instead of a tall stack,
an "About the developer" button links to the portfolio, and `share.jpg` (logo, headline, editor)
replaces `og.jpg` as the image for shared links. The phone header is one row with a
menu button (`SiteNav.jsx`). On the live site the page, its files,
the share image and the web app load. Not checked: the WhatsApp and LinkedIn previews themselves.

The hero buttons then moved from a separate right-hand column to the left edge under the
introduction (`.heroActions`): larger, with record and download icons, and full width on phones.
Checked in Chromium at 375, 768, 1020 and 1440 px, and in dark at 1440, with the production build.

## Custom domain recedit.xyz (30 December 2026)

GitHub Pages now uses `recedit.xyz` (DNS at Spaceship). The site is built for the domain root, and
canonical, social and sitemap links always use `https` (`landing/app/site.mjs`). The old GitHub
address redirects to the domain, so browser recordings made there are no longer reachable.

The domain went live the same day: verified on GitHub, certificate issued for `recedit.xyz` and
`www`, and Enforce HTTPS turned on. The home page and web app load. Not checked: a recording and
export at the new address (still in `to-do.md`).

## MCP permissions in groups (31 December 2026)

Released in v1.1.1 (web, Mac and Android). The dialog listed 23 permissions with no sign that they cover all 210 tools. No
permission was missing; what each one unlocks was not shown.

- The 23 permissions are in six groups. Allow, Ask or Off can be set for everything, one group or
  one permission. Each permission lists its tools, and search finds permissions and tools.
- "Ask" for everything now sets every permission to Ask. The old "Ask all" button left four allowed.
- MCP settings opens the same dialog instead of a second list.
- Names, order, defaults and checks of the permissions are unchanged. `permissions.dart` is for
  display only; `Integration.authorize` still decides.
- `test/mcp_permissions_test.dart` calls every tool with permissions removed and compares what the
  app asks for with the list. The 15 tools in `_notReached` are only partly covered.

Checked: `flutter analyze`, `flutter test` (303 passed), and rendered pictures of the dialog in dark,
light and at phone width. Not checked: the running app.

## Voice fading towards the end on Mac (31 December 2026)

Released in v1.1.1 (web, Mac and Android). The sound mix set volume 0 where a clip's sound ends, about 25 ms before the picture
ends in a normal recording. AVFoundation slides between two `setVolume` points instead of jumping, so
the voice faded over the whole clip and was almost silent in the last second. The same happened before
gaps and between clips with different volumes. Recordings themselves were never changed.

- `EditComposition.mix` now holds each level with a flat `setVolumeRamp` and adds nothing for gaps,
  which have no sound. Playback and export share this mix. Web uses constant gains and is not affected.
- `getVolumeRamp` reports steady levels even when the sound fades, so the new test
  `soundKeepsItsLevelUntilTheEndOfEveryClip` measures the mixed samples.
- The test movie helper feeds sound and picture as each is ready; longer movies used to hang it.

Checked: the new test fails with the old mix and passes with the new one, and
the whole Mac suite passes. Not checked: the running app.

## MCP reliability, folders and voices (31 December 2026)

Released in v1.2.0 (web, Mac and Android). It fixes a review of the MCP tools and the
questions that still appeared after every permission was allowed.

Why it failed:

- In a project with clips `edit['ranges']` is empty, but silence analysis, cuts and the waveform read
  it. That gave "No element", "Invalid edited range" and "Cannot remove complete recording".
- Permissions were never saved, "Allow all" left auto-apply off, and a recording always asked.
- macOS speech recognition gives several results for a long sound and only the last one was kept.

What changed:

- **Questions.** Permissions and auto-apply are saved. "Allow all" also applies edits and starts
  recordings without asking, and the dialog says so. Questions have "Always allow". While one is open,
  clients get `waiting_for_user` instead of a long silence.
- **Clips.** Silence, cuts, trims, markers, waveform, frames and speech use the clips. A cut removes that
  time from every track. `sourceMs` is the time in the asset, given with its `assetId`.
- **Speech.** Long sound is transcribed in pieces of about 50 seconds, joined at pauses. A newer Apple
  engine is used on macOS 26, which adds Hindi; macOS may download the model. Results report
  `requestedMs`, `coveredMs` and `partial`. Old transcripts are made again (cache key `|v2`).
- **Queue.** Calls wait their turn (16 waiting, 60 seconds). Analyses wait in a queue and keep their
  result by operation id. After a cancel the next one starts when the native job has ended.
- **Smaller answers.** Edits return `changed` and `createdIds`; `detail: "full"` gives the old form.
  `tools/list` shows the core tools; `find_tools` and `call_tool` reach the others, and every old name
  still works. Settings has "Show every tool".
- **Folders.** The user chooses an import and an export folder in Settings → MCP integration
  (security-scoped bookmarks). `list_import_files` and `import_files` use relative paths; links, hidden
  files and paths that leave the folder are refused. An export there never replaces a file. The app's own
  import takes several files at once.
- **Sound.** New asset kind `audio` (M4A, MP3, WAV, AIFF, CAF). `list_voices` and `create_voice_clip`
  speak text with the voices installed on the Mac, offline; the Assets menu has **Create voice**. An AI
  app can also import its own voice or music and place it on an audio track.
- **Loudness.** An export can be brought to a target such as -14 LUFS (BS.1770, peaks under -1 dBFS).
- **Also.** A finished export reports progress 1. A contact sheet's `maximumWidth` limits the whole
  image. Mac preview plays sound under pictures and placeholders. Imports at the same time no longer
  overwrite each other. Waveforms have no gaps with long audio buffers.

Found in the final review and fixed: a cancelled analysis let the next one start while the native job
still ran; a queued silence job could close an open preview; auto-apply for edits also started
recordings without a question (now only "Allow all" does); silence removal failed on a timeline with
only a camera; new tracks for audio files were named "Microphone".

Checked: `flutter analyze`, 372 Flutter, 68 Mac (1 skipped), 74 web, bridge and Android unit tests, and
builds of the web app and landing page. A synthesized English recording of 171 seconds was transcribed
completely by the new engine.

**Trial in the Mac app (31 December 2026).** A separate copy (own id, library, Keychain item and port)
was driven by a scripted MCP client, with real taps in Settings and the permissions dialog. Passed:
Approve, Reject and Always allow; "Allow all" and both folders kept after a restart, then no question;
import of MP4, MP3, M4A and PNG, with a link and a text file left out; silence cuts, trims, undo, waveform
and frames in a project with clips; a full transcript of 173 seconds; English and Hindi voices; a 720p
export to the folder measured at -14.0 LUFS. The trial found these, now fixed:

- A question asked while the window was hidden did not get its time limit until the window was drawn, so
  every later call was refused. The time now starts with the question.
- Music under a voice clip was refused as overlapping. Without a named track it now gets a free audio track.
- Errors from the Mac app arrived as "MediaFailure". Their text now reaches the client and the user.
- Apple's on-device Hindi model counts time at half speed. RECedit corrects it (`correctHindiTimes`).
- An argument that a tool does not have is named in the error.

After these fixes: 376 Flutter, 70 Mac (1 skipped), 74 web, bridge and Android unit tests passed; the
Mac and Android releases, web app and landing page build. The trial set the folders without the macOS folder window. Not checked: a real AI app, real recordings, starting a
recording, and listening to the result. These are in `to-do.md`.

## Pigeon models in their own files (1 January 2027)

`pigeons/recorder.dart` now holds only the calls (332 lines, was 716). The data classes and enums are in
`pigeons/models/`: `recording`, `project`, `video`, `audio`, `speech`, `mcp` and `phone_camera`.

Pigeon 31.1.0 reads one file and refuses other imports, so `tool/pigeon.dart` joins the files in import
order into `.dart_tool/pigeon/recorder.dart` and runs Pigeon on that. Generate with
`fvm dart run tool/pigeon.dart`; the older command in the entries above no longer works. The script stops
when a file in `models/` is not imported.

Checked: the generated Dart, Swift and Kotlin files were deleted and generated again, and are identical to
the committed ones. No app code changed.
Analyze, 376 Flutter, 74 web, bridge and Android unit tests passed, and the Mac app and its tests build.
The Mac tests were not run, because the installed app was open.

## Feature folders and Riverpod notifiers (1 January 2027)

On the branch `refactor/feature-layers`, not merged. The plan is
[STRUCTURE_AND_RIVERPOD_PROMPT.md](STRUCTURE_AND_RIVERPOD_PROMPT.md). The app should behave as before.

- **Folders:** every feature uses `domain`, `application`, `data` and `presentation` (with `controllers`,
  `screens` and `widgets`), and only the ones it needs. Theme, shared widgets and the workspace are in
  `lib/core/`. Paths in older entries above are the old ones.
- **Providers:** the five `ChangeNotifierProvider`s are plain `Notifier`s with immutable state:
  `setupProvider`, `phoneCameraProvider`, `recordingProvider` with `developerProvider`,
  `workspaceProvider` and `mcpProvider`. Automatic retry is off. `EditorController` stays a
  `ChangeNotifier`.
- **Recording:** one class did the recording and the developer timer; now there are two notifiers. The
  microphone level and the time rebuild only the widgets that show them, not the whole studio. Both
  live as long as the app. The plan said `autoDispose`, but the old controller was never disposed
  either: `sessionStateProvider` kept it alive.
- **Workspace:** the preferences stay when the project list fails, and MCP access is restored from them
  in the same step that ends loading.
- **MCP:** `McpNotifier` is the only place that holds permissions. `Integration` is a plain class that
  runs the tools and reads the permissions again at every check.

Small differences: the first device, recorder and preferences requests start one microtask later. If the
studio closes while an MCP client waits for a device list, the client can get the list from before the
refresh. After the app's providers are disposed, MCP permits nothing.

Checked: analyze clean, 455 Flutter tests (79 more than before), the bridge test, the web build and the
Mac debug build; `MCP_TOOLS.md` is unchanged. A separate review of the whole diff found no serious or
minor problem. No Swift, Kotlin or JavaScript changed, so the web engine, Android and Mac unit tests
were not run. Not tried by hand: the real app, a real phone, recording, and a real AI app.

**Hand test of the branch (1 January 2027).** Web build in a browser: import, play, split, undo, MP4
export (1920 × 1080, 10 s), favourite, Trash and restore, theme and edits kept after a reload, and MCP
through the local bridge (pairing, reads, a split approved, a second one rejected). Passed. Mac app (a
separate copy with its own id): it opened, and the setup layout and the pairing code worked; Cancel
closed the port. With full-screen control, later the same day, it also passed import, play, split,
undo, export (H.264 and AAC, 1920 × 1080, 10 s), favourite, Trash and restore, and MCP (server on,
reads, a split applied, a second one rejected). Found: the two items added to `to-do.md`. Not tried:
recording (needs the permissions granted by the user) and a real phone.

**Export button fixed (1 January 2027).** `export()` now calls `e.refresh()` after the dialog closes,
so the button and the status bar no longer stay in the exporting state. A widget test in
`test/playhead_test.dart` failed without the change. Analyze clean, 456 Flutter tests passed; not
tried again in the real app.

**Release v1.2.1 (1 January 2027).** PR #8 merged to `master` (`c8e0464`); GitHub release with the Mac
zip (universal, ad-hoc signed) and the Android APK (same debug key as before), built from that commit.
Before it: analyze clean, 456 Flutter tests, web engine, bridge, Android unit and Mac unit tests
passed. The release builds of the apps were not run.

**Settings kept while the library loads (1 January 2027).** A load read the preferences and replaced
everything with the answer. A setting changed in the meantime went back to the older value, and the next
save wrote that value, so MCP access that was turned off could return after a restart. A setting changed
before the first load ended was also saved alone and removed all the others. `WorkspaceNotifier` now
makes the changes again on top of the answer, and a save waits for the first load. Five tests in
`test/workspace_test.dart`; four failed before the change, one of them for MCP access. One older test
expected the wrong behaviour and was replaced. Not tried in the real app.

**Project access chosen while the settings load (1 January 2027).** `setAuthorized` did not record the
choice, as the other permissions do. A project allowed before the first load ended was saved only with
the next change, and one that was removed came back. Both are now kept and saved when the load ends. A
test in `test/mcp_state_test.dart` failed before the change. Not tried in the real app.

## Phase 11, part 2 · Publishing to YouTube (January 2027)

The project title, description, tags and thumbnail of Phase 11 now go to YouTube with the video. Handoff:
[phase_11](phase_11/README.md).

**Upload to YouTube (1 January 2027, branch `feat/youtube-upload`).** The Project panel on Mac has an
**Upload to YouTube** button. It saves the text being typed, renders the whole timeline into a temporary
file (H.264, size and bitrate of the export dialog), and sends it with the title, description, tags,
visibility and the "made for kids" answer. Private is the default. There is no server: the user makes a
"Desktop app" client in Google's Personal mode and chooses its JSON file, because Google does not allow
client secrets in open source code. Sign-in uses the system browser, PKCE, a random state and a listener
on 127.0.0.1 that closes after one answer or five minutes. The client and the refresh token are in the
Keychain (`RECedit.YouTube`) and do not cross to Flutter. Only the scope `youtube.upload` is asked for.

The upload goes in parts of 16 MB. After a failure it asks YouTube how much arrived and continues there,
so a lost last answer does not create a second video. Redirects are refused, and the movie goes only to
`https://*.googleapis.com`. Access is checked before rendering. Closing the app cancels the upload and
removes the temporary file; a leftover from a crash is removed at the next upload. The Mac app now has the
`network.client` entitlement, which a sandboxed app needs for outgoing connections. Before this it had none.

New: `YouTubeApi` in Pigeon, `macos/Runner/Media/Publishing/`, `lib/features/youtube/`, the capability
`supportsYouTube`, 12 Swift tests against a fake Google and 13 Flutter tests. Analyze clean, 474 Flutter
tests passed, Android Kotlin compiles. Of 82 Mac tests, `latePhoneFramesKeepTheirCaptureTime` failed while
three suites ran together and passed alone. Not tried: a real Google account, a real upload, the real app.

**YouTube setup in Settings (2 January 2027, same branch).** Choosing the Google file, connecting and
disconnecting moved from the upload dialog to **Settings → YouTube** (Mac only), because they are done once
for all projects. The page has the whole guide: how to get the JSON file, turn the API on, connect, and fix
common problems. Without a connection, the upload dialog only offers **Open Settings** and follows the
connection made there. A sign-in that waits in the browser survives leaving the page. One shared client for
all users was discussed and not chosen: each user keeps an own client file. Checked with Flutter tests and
rendered pictures of the page; not tried in the real app or with a real Google account.

**Setup guide checked with the real page (2 January 2027, same branch).** The user opened Google's Personal
mode page with the button in the app; it offers "Create a new project" and the type Desktop app. A first try
had shown "URL not found" and "Select a project", so the guide now names what the page shows, and says to
choose `personal-mode-app` before enabling the API. The longer way through an External project is only in
`docs/YOUTUBE_SETUP.md`.

**Thumbnail, schedule, link and channel page (2 January 2027, same branch).** The user connected and uploaded
a real video; title and tags arrived. Then four things were added:

- A project's own thumbnail goes up after the video (`thumbnails.set`). WebP becomes JPEG first. If this step
  fails, the upload still counts as done and the dialog says why. "Use this thumbnail on YouTube" in the
  Project tab does the same for a video that is already there.
- Visibility "Scheduled" sends `publishAt` with a private video. A time in the past is refused, because
  YouTube would publish at once.
- The project's video is kept in `youtube.json` in the project folder, apart from `project.json`, so the edit
  schema did not change and a duplicated project starts without it. Only the newest video is kept. A link can
  be added by hand and removed; neither touches the video.
- Home has a YouTube button while YouTube is connected: channel, link, subscribers, views, scheduled videos and
  the 50 newest uploads (`channels`, `playlistItems` and `videos`, 3 quota units). This needs the second scope
  `youtube.readonly`. Older connections keep uploading and are asked to connect again. Google lets the user
  tick the scopes one by one, so the Keychain also notes whether reading was allowed.

At start the app only asks the Keychain whether the connection exists, without opening it, so an updated app
does not ask for a password before YouTube is used. Checked with 21 Swift tests against a fake Google, Flutter
tests and rendered pictures. Not tried with the real YouTube: these four additions.

**New time and the way to the project (2 January 2027, same branch).** A scheduled video can be moved with
"Change time", on the YouTube page and in the Project tab. YouTube resets what a change leaves out (embedding
and public statistics would be turned off), so the Mac reads the status first and sends it back with only the
time changed. It refuses a past time and a video that is no longer scheduled, because both could publish it or
take it back. This needs the scope `youtube.force-ssl`; Google offers no smaller one for changing a video. The
user can leave its box empty and keep everything else.

"Edit project" on the YouTube page opens the project that keeps the link of a video. The card in the Project tab
says "Scheduled on YouTube" with the time until the video is public. Opening the YouTube page brings the cards up
to date with changes made on YouTube.

Fixed: when the channel could not be read, the page checked the connection, which rebuilt the page, which read
the channel again, without end. The test for it fails with the old condition.

**Thumbnails as PNG (2 January 2027, same branch).** AI clients sent WebP, because `set_project_thumbnail` takes
only 48 KB. The MCP descriptions now ask for PNG at full size and point to the chunked upload for larger
files; JPEG and WebP stay accepted for pictures that already have that format. On the way to YouTube, WebP now
becomes PNG instead of JPEG, except when the PNG would be over YouTube's 50 MB.

While a project's video is scheduled, the Project tab hides "Upload to YouTube", so that it is not uploaded
twice by mistake. "Upload again…" is in the card's menu.

**Thumbnail from an asset (2 January 2027, same branch).** An AI client imported a 400 KB PNG but could not make
it the thumbnail: it would have had to write over 500,000 base64 characters itself. The new MCP tool
`set_thumbnail_from_asset` takes only an `assetId`, for example after `import_files`. The app copies the image
file byte for byte (PNG, JPEG or WebP up to 10 MB) and refuses other kinds of assets with the reason. It is one
of the tools listed by default, needs the same permission as the other thumbnail tools, and works on the Mac and
in the browser. The chunked upload stays for clients that run a script.

Merged to `master` on 2 January 2027, after the user tried it with the real YouTube. No Mac release was made.

**Release 1.3.0 (2 January 2027).** Mac zip (universal, ad-hoc signed) and Android APK (same debug key as
before), both built from the commit tagged `v1.3.0`. The landing page has a "Straight to YouTube" section, its MCP
tool list was refreshed (217 tools), and the phone section no longer says "New in". Checked at 1280 and 375 px.

**Instagram Reels (2 January 2027, branch `feat/instagram-upload`).** The Project tab has "Publish to Instagram",
and Settings → Instagram the one-time setup. RECedit uses Facebook Login, because only that way accepts a file from
the Mac; Instagram's own login wants a public web address. The user adds the ID and secret of their own Meta app in
a Mac window, so the secret never reaches Flutter. The browser brings the answer to `http://localhost`, and the
Page's token is kept in the Keychain.

Publishing renders an MP4 with its index first, makes a container, sends the file, waits until Instagram has
prepared it, and publishes. Nothing is public before the last step: a broken upload starts again with a new
container, and Cancel works until then. If the answer to the last step is lost, RECedit asks Instagram whether the
Reel is public before it tries again. The link is kept in `instagram.json` next to the project. Height, frame rate
and bitrate are lowered when needed to fit Instagram's limits. The guide widget is now shared with YouTube.

Tested with a stand-in for Meta only. Open: see "Not certain yet" in `docs/INSTAGRAM_SETUP.md`.

First real sign-in: it returned to the Mac with all permissions, but found no Page; a second try said that the code
had been used. Codes now go to Facebook with POST, because macOS may repeat a GET. When the list of Pages has no
Instagram account, RECedit also asks for the Pages that the user chose in the browser, and the message says whether
the Page or its Instagram account is missing.

Connecting worked with a real account after the user ticked the Page and the Instagram account by name ("current
only") and tried again; what made the last try succeed is not known. The guide now has these screens and answers.
YouTube and Instagram have their own logos in the app (`core/widgets/brand_logo.dart`), drawn without a package.

The user published the first real Reel. A project that is already on YouTube or Instagram now hides its upload
button, not only while a video is scheduled; "Upload again…" and "Publish again…" are in the cards' menus.

Released as v1.4.0. Handoff: [Phase 11, part 3](phase_11/INSTAGRAM.md). `docs/COMMANDS.md` lists all commands, and
`tool/update_mac_app.sh` updates the local Mac app after a checked backup. A release build can keep an old
`App.framework` and then has an invalid signature; the script sets the products aside and builds again.

After the release, other people liked and commented on the first Reel, so it was visible to everybody. The guide still
says what to do if that is not so. Work on LinkedIn starts on `feat/linkedin-upload`, with the setup
guide `docs/LINKEDIN_SETUP.md`.

**LinkedIn posts (2 January 2027, branch `feat/linkedin-upload`).** The Project tab has "Post to LinkedIn", and
Settings → LinkedIn the one-time setup with the user's own LinkedIn app. The sign-in needs the app's secret, asked for in
a Mac window (`AppSecretSheet`, now shared with Instagram), and comes back to the fixed address `http://localhost:47811/`,
because LinkedIn accepts only an address entered before. The connection lasts about 60 days; Settings shows its last day.

Posting renders an MP4, sends it in the parts that LinkedIn asks for, waits until it is ready and makes the post. Only a
broken part is sent again. Special characters in the text are marked, because LinkedIn reads them as commands, and
hashtags become real ones. LinkedIn cannot be asked whether a post exists, so after a lost answer RECedit does not try
again and sends the user to their profile. The link is kept in `linkedin.json` next to the project.

The first real sign-in ended on LinkedIn's page "Bummer, something went wrong": the LinkedIn app had only
`w_member_social`, because the product "Sign In with LinkedIn using OpenID Connect" was not added. After that, connecting
worked and the user posted a first real video. Both guides now ask to check the three scopes first. Open: see "Not
certain yet" in `docs/LINKEDIN_SETUP.md`.

**Publish tab (2 January 2027, branch `feat/publish-page`).** The editor has a third tab beside Assets and Project. It
shows on which platforms the video already is, with links, and replaces the three upload dialogs and the three buttons
in the Project tab. The research and the brief are in [PUBLISH_PROMPT.md](PUBLISH_PROMPT.md).

Nothing is ticked at first, and each platform can still be unticked on the check page, so that one click never sends the
video where the user did not choose. Each platform has its own texts, which follow the project's title,
description and tags until they are changed; they are saved as `publishTexts` in the project. "Check before uploading"
shows everything that goes out, and only its button sends. All chosen uploads start together from the same copy of the
edit. Movies are made one after the other (`UploadMovie`), because two at once are not faster; sending overlaps. One
failure or cancel does not touch the others. The uploads belong to the app, not to the editor, so the user can edit on or
close the project. The Mac does not fall asleep meanwhile, and quitting asks first. A message with the link stays in
the corner of every screen until it is closed.

MCP: `update_publish_texts` previews or writes the texts for YouTube, Instagram and LinkedIn, and
`get_project_metadata` returns them. No tool can publish.

Checked with stand-ins for the three platforms; not yet with real accounts. One existing Mac test about late phone frames
failed once while other work ran on the Mac, and passed when the suite ran alone.

After the user saw the first version: nothing is ticked at first, the check page has a tick per platform, and YouTube's
private, public or scheduled choice is on its card and on the check page. Installed on the user's Mac with a checked
backup, then merged together with LinkedIn. Not released.

**Homepage around publishing (2 January 2027).** The headline is now "Record. Edit. Publish." and a picture-led section
shows the Publish tab in three steps: choose, check, keep working. The pictures are the real interface with made-up
accounts. LinkedIn is among the platforms. The small print says that v1.4.0 does not have the Publish tab or LinkedIn
yet. Checked in the built-in browser at 1280, 900 and 390 px, light and dark; the static build passes.

**Release v1.5.0 (2 January 2027).** LinkedIn posts, the Publish tab and the new homepage. The user chose to release before
trying the Publish tab with real accounts; the release notes say so.
