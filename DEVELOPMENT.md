# FrameCast development tracker

Each row is a separate proposed phase. Begin an implementation phase only on explicit request.

| Phase | Completion criterion | Status |
| --- | --- | --- |
| 0 · Baseline | Inspect the scaffold and tools, document requirements, architecture and phases | Complete |
| 1 · Control path | Flutter and Riverpod show a typed status returned by Swift through Pigeon | Pending |
| 2 · Screen source | Request screen access, select a display or window, start and stop its native stream | Pending |
| 3 · Camera and microphone | Request device access and receive timestamped native video and audio samples | Pending |
| 4 · Composited preview | Render the fixed layout in Core Image and display it through a Flutter Texture | Pending |
| 5 · Recording | Write the preview composition and synchronized microphone audio to a playable local file | Pending |
| 6 · Playback | Open the recorded file in an embedded native AVKit player | Pending |
| 7 · End trimming | Select and preview a retained start and end using AVKit | Pending |
| 8 · Middle cuts | Remove one or more interior ranges and preview retained audio and video in order | Pending |
| 9 · Export | Export the retained timeline as a local MP4 and verify playback and duration | Pending |

## Inspected baseline

The existing Flutter scaffold uses the package name sr_tool. The project SDK is Flutter 3.50.1 stable with Dart 3.14.0. The shell default is Flutter 3.44.4 with Dart 3.12.2. On this machine, macOS 26.4 on arm64, Xcode 26.4, Swift compiler 6.3 and macOS SDK 26.4 are installed. The Xcode project specifies Swift language mode 5.0 and macOS deployment target 12.0. Riverpod and Pigeon are future dependencies. The existing Flutter widget test exercises the template counter. The native RunnerTests file is a placeholder.

The installed SDK's SCStream.h marks the base screen stream API available from macOS 12.3. Propose raising the minimum to 12.3 when introducing capture. Verify individual symbols and dependency minimums in that phase. If retaining 12.0 support is required, guard the capture feature and report its availability to Flutter.

## Proposed execution flow

1. A Flutter control calls a Riverpod controller. The controller calls the generated Pigeon host API. Swift owns capture session lifetimes and reports status, errors, source IDs, texture IDs and finished file locations through typed messages.
2. ScreenCaptureKit provides display or window samples. AVFoundation supplies camera and microphone samples. Drive composition from screen frames, reusing the latest camera image. Schedule output ticks if the screen stream pauses on static content so the camera continues moving.
3. Use one Core Image rendering path for preview and recording. Fit the screen without distorting it, center-crop the webcam to a square, apply rounded masks and composite both over navy. Keep spacing, radii and color in the native layout. Exact values await visual review.
4. Render to pooled pixel buffers on a serial media queue, reuse the Core Image context and retain only the latest preview buffer. Synchronize the handoff to the Flutter texture reader. Release replaced buffers when consumers finish. Pass the same composed image to AVAssetWriter while recording, applying bounded backpressure. Align microphone samples and video presentation times to a common timebase.
5. Finalize the writer before passing the file to AVKit. Embed the player view on the main thread. Translate native end-trim selection and subsequent middle cuts into ordered retained source-time ranges. Assemble matching audio and video ranges with AVMutableComposition for preview and AVAssetExportSession for MP4. Preserve the source recording.

## Manual baseline check

Launch the scaffold with `~/fvm/versions/3.50.1/bin/flutter run -d macos` and press the increment button. Expect the template counter to advance. Capture controls and permission prompts belong to later phases. If launch fails, compare the active Xcode path and deployment target with the baseline above. Permission, device, A/V sync and export tests belong to their respective phases.

## Phase 0 verification

With ~/fvm/versions/3.50.1/bin/flutter, `analyze --no-pub` reported no issues, `test --no-pub` passed the counter smoke test, and `build macos --debug --no-pub` produced sr_tool.app. Xcode warned that the Flutter Assemble script runs on every build. The first attempt with the shell-default Flutter passed analysis but failed test and build because its Dart compiler was older than the resolved package language version. Interactive launch and hardware checks were not executed.
