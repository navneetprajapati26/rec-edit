# FrameCast development tracker

Each row is a separate proposed phase. Begin an implementation phase only on explicit request.

| Phase | Completion criterion | Status |
| --- | --- | --- |
| 0 · Baseline | Inspect the scaffold and tools, document requirements, architecture and phases | Complete |
| 1 · Project foundation | Build the dark macOS shell, session model, dependencies and native media directories | Complete |
| 2 · Typed recorder bridge | Fetch system metadata and exercise native timer callbacks through Pigeon | Complete |
| 3 · Media setup | Check/request native permissions and refresh typed camera, microphone, display and window choices | Complete |
| 4 · Recording and playback | Select devices, preview a single native composite, record synchronized MOV and play in AVKit | Implemented · live hardware acceptance pending |
| 5 · Editing and export | Trim ends, remove middle segments and export MP4 | Pending |

## Historical Phase 0 baseline

The existing Flutter scaffold uses the package name sr_tool. The project SDK is Flutter 3.50.1 stable with Dart 3.14.0. The shell default is Flutter 3.44.4 with Dart 3.12.2. On this machine, macOS 26.4 on arm64, Xcode 26.4, Swift compiler 6.3 and macOS SDK 26.4 are installed. The Xcode project specifies Swift language mode 5.0 and macOS deployment target 12.0. Riverpod and Pigeon are future dependencies. The existing Flutter widget test exercises the template counter. The native RunnerTests file is a placeholder.

The installed SDK's SCStream.h marks the base screen stream API available from macOS 12.3. Propose raising the minimum to 12.3 when introducing capture. Verify individual symbols and dependency minimums in that phase. If retaining 12.0 support is required, guard the capture feature and report its availability to Flutter.

## Proposed execution flow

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
| lib/main.dart | Install ProviderScope and configure the FrameCast dark app theme. |
| lib/features/studio/session_state.dart | Define the session enum, display labels and initial-state provider. |
| lib/features/studio/studio_screen.dart | Watch the provider and display the session label. |
| test/widget_test.dart | Exercise the idle launch state and the UI with an overridden provider. |
| macos/Runner/MainFlutterWindow.swift | Install the Flutter view controller, size the window content to 1100 × 700 points and center it. |
| macos/Runner/Configs/AppInfo.xcconfig | Set the macOS product name to FrameCast. |
| macos/Runner.xcodeproj/project.pbxproj and its shared Runner.xcscheme | Set the deployment target to 14.0 and align product references, test host and scheme with the app name. |
| macos/Runner/Media/{Capture,Composition,Recording,Preview,Editing}/.gitkeep | Preserve the five directories for future Swift sources. Placeholders have no runtime behavior. |
| DEVELOPMENT.md | Track phase scope, verification and the manual handoff. |

### Startup and ownership

AppKit loads MainFlutterWindow from the nib. Swift's `override func awakeFromNib()` specializes an inherited lifecycle callback, and `super.awakeFromNib()` calls its inherited implementation. The native window retains its FlutterViewController through contentViewController. AppKit window operations run on the main thread. The Dart entry point installs the provider scope and the studio watches sessionStateProvider. The idle label is rendered entirely in Flutter. There is no cross-language application call, media queue or frame allocation in this phase.

The minimum of macOS 14 accommodates the base ScreenCaptureKit stream API (12.3) and is supported by the installed 26.4 SDK and host. Future phases must still check individual APIs. MainFlutterWindow.swift is already in Runner's Sources build phase. When introducing a Swift file in one of the media directories, add it to Runner target membership and verify Compile Sources and the macOS build.

### Manual acceptance

Use `~/fvm/versions/3.50.1/bin/flutter run -d macos`. Expect a centered, resizable FrameCast window with dark content and “Session · Idle”. Resize it and check that the title and status remain centered. An older shell-default SDK can cause language-version failures. A Mac below 14 cannot launch this build. If a future native class is missing at compile time, inspect Runner target membership.

### Executed checks

With Flutter 3.50.1, `flutter analyze` reported no issues, `flutter test` passed both widget tests, and `flutter build macos` produced the release FrameCast.app. The built bundle's LSMinimumSystemVersion is 14.0. Interactive window appearance and launch on a physical macOS 14 installation remain manual checks.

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

Camera and microphone choices use AVFoundation uniqueID. Displays prefer a Core Graphics display UUID and fall back to the current display ID. A window's WindowServer ID applies to that live window; reopening the same document may produce a new ID. The window dropdown includes on-screen, normal-layer application windows outside FrameCast. A screen enumeration error leaves camera and microphone results available.

### Manual acceptance

Run `fvm flutter run -d macos` and open **Media setup**. Check each permission before requesting it. Request each independently. Verify denial and restricted-device messaging, and enable denied access under System Settings → Privacy & Security when desired. After a screen grant, quit FrameCast completely and reopen if preflight or enumeration still fails. A hot reload does not restart the macOS process.

Select sources, unplug a device or close the selected window, and press **Refresh devices**. Verify the missing selection clears, other valid selections survive, and empty categories have disabled dropdowns. Reconnect and refresh. Compare displays and windows against the visible desktop. Hardware tests and changes to privacy settings require manual execution.

### Phase 3 verification

`fvm flutter analyze` found no issues. `fvm flutter test` passed all four tests, including two fake-host discovery tests. Both `fvm flutter build macos --debug` and `fvm flutter build macos` succeeded. Inspection with codesign confirmed App Sandbox, camera and audio-input entitlements in both signed bundles. Live permission dialogs, physical device changes and screen access after relaunch remain manual checks.

## Phase 4 · Recording and playback report

The combined phase replaces the earlier separate capture, composition, recording and playback milestones. It ends at local MOV playback. The current attachment contains numeric layout instructions only. The compositor follows those values. Visual comparison against the intended reference remains open.

### Reading order and file inventory

Read the architecture first, then lifecycle and Pigeon to understand ownership. Trace a camera frame through synchronization, composition and texture delivery. Follow the same frame through encoding and playback. All paths in the native media column below are relative to macos/Runner/Media.

| Guide | Implementation and responsibility |
| --- | --- |
| [01 Architecture](docs/phase_4/01_recording_architecture.md) | lib/features/studio/studio_screen.dart and session_state.dart display the preview, session status, controls and playback. lib/features/setup/setup_controller.dart keeps a single display or window selection. |
| [02 Camera](docs/phase_4/02_camera_capture.md) | Capture/CameraCaptureManager.swift builds and tears down the shared AVFoundation session. |
| [03 Screen](docs/phase_4/03_screen_capture.md) | Capture/ScreenCaptureManager.swift filters and monitors the source. macos/Runner/DeviceDiscoveryManager.swift shares the display ID lookup. |
| [04 Microphone](docs/phase_4/04_microphone_capture.md) | CameraCaptureManager also delivers PCM to the synchronizer, which computes meter levels. |
| [05 Composition](docs/phase_4/05_video_composition.md) | Composition/VideoLayout.swift defines rectangles and fit math. Composition/VideoCompositor.swift renders the shared Rec.709 image. |
| [06 Timing](docs/phase_4/06_frame_synchronization.md) | Recording/FrameSynchronizer.swift converts clocks, schedules frames, bounds inputs and serializes writer operations. |
| [07 Texture](docs/phase_4/07_flutter_texture.md) | Preview/PreviewTexture.swift manages the shared Flutter pixel buffer. |
| [08 Encoding](docs/phase_4/08_video_encoding.md) | Recording/VideoWriter.swift writes and validates H.264/AAC MOV files. |
| [09 Pigeon](docs/phase_4/09_pigeon_communication.md) | pigeons/recorder.dart defines the contract. lib/generated/recorder.g.dart and macos/Runner/Recorder.g.swift are generated. macos/Runner/RecorderBridge.swift forwards commands. lib/features/studio/recording_controller.dart and lib/features/developer/developer_controller.dart share a single receiver. |
| [10 Lifecycle](docs/phase_4/10_recording_lifecycle.md) | Recording/RecordingManager.swift owns transitions. macos/Runner/MainFlutterWindow.swift and AppDelegate.swift register services and coordinate shutdown. macos/Runner.xcodeproj/project.pbxproj includes the native sources. |
| [11 Playback](docs/phase_4/11_video_playback.md) | Preview/PlayerFactory.swift creates the native AVPlayerView and handles playback commands. |
| [12 Performance](docs/phase_4/12_memory_and_performance.md) | Performance review, resource bounds, profiling and diagnostic counters. |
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

1. Launch the current app directly with `open build/macos/Build/Products/Release/FrameCast.app`. Open Media setup. Grant each required permission and quit and reopen this same build if requested.
2. Select a camera, microphone and display. Return using the back arrow. Start preview. Check the fitted screen, rounded corners, navy margins, camera crop and responsive microphone meter. Verify FrameCast is excluded.
3. Leave the screen static while moving in front of the camera. Stop preview, switch a device and preview again. Repeat with a window.
4. Start recording, clap visibly and speak. Minimize FrameCast, work in Android Studio, return, clap again and stop. Wait for Saving recording to complete.
5. Listen for sync at both claps. Verify seeking, play/pause, replay, fullscreen, total duration and Reveal in Finder. Verify the MOV has 1080p H.264 video and AAC narration.
6. Record another video without relaunching. Confirm both files remain in Application Support/FrameCast/Recordings inside the application container.
7. On disposable takes, close a selected window, disconnect an external device, deny access and retry, and quit while recording. Check cleanup and any recovered movie. Use a controlled low-space test volume for storage failure tests.
8. Run a longer take and compare the debug FPS and drop counters with memory use, CPU/GPU load and audible sync.

### Five review questions

1. Why does starting all streams at independent zero times lose microphone timing?
2. How can a static screen produce a moving webcam at 30 FPS?
3. Who retains the rendered pixel buffer while Flutter and AVAssetWriter use it?
4. Why does a main-actor recorder need a transition guard across await?
5. Why does playback wait for finishWriting and track validation?
