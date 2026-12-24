# FrameCast development instructions

FrameCast is a local macOS application for recording YouTube tutorials. Its developer is experienced in Flutter and is learning Swift, Pigeon and native macOS multimedia. Teach through small, working increments.

## Product and layout

Capture one selected display or application window, a webcam and microphone audio. Show the live combined image, record it with synchronized sound, play it back, trim the beginning and end, remove unwanted middle segments and export the retained material as MP4.

Use one predefined 16:9 canvas with a dark navy background. Put the large screen image on the left and a square webcam image at the bottom-right. Round the corners of both images and leave the area above the webcam empty. Exclude dynamic layout editing and additional video effects.

## Architecture

- Build the application UI in Flutter and manage UI state with Riverpod.
- Use generated Pigeon Dart and Swift interfaces for commands, identifiers, metadata, state and errors. Keep raw frames native.
- Implement media processing in Swift. Use ScreenCaptureKit for screen or window capture and AVFoundation for camera and microphone capture.
- Composite with Core Image. Present the composite through a Flutter Texture and encode the composite and microphone audio with AVAssetWriter.
- Use AVKit for native playback and end trimming, and AVAssetExportSession for final MP4 export.
- Exclude FFmpeg, third-party screen recording packages, backends, cloud services and AI features.

## Working agreement

1. Implement only the explicitly requested phase. Stop at its boundary and update DEVELOPMENT.md with its status.
2. Keep changes small and understandable. Use meaningful names and introduce abstractions only when the phase needs them.
3. Separate Flutter UI from native media processing. Keep expensive capture, composition, encoding and export work off the main thread.
4. Follow the installed Flutter, Xcode and macOS SDK versions. Verify the availability of each native API against the deployment target.
5. Limit edits to relevant files. Preserve sandboxing and security controls. Discuss architectural changes before making them.
6. Run available builds, static analysis and tests after each phase. Record commands, outcomes and blockers. Clearly distinguish executed checks from manual checks on the developer's Mac.

## Phase handoff

Explain the following after each completed phase, marking items inapplicable when appropriate.

1. Functionality delivered.
2. Files created or modified.
3. Responsibility of each file.
4. Execution flow from Flutter to Swift.
5. Important native APIs introduced.
6. Important Swift syntax introduced.
7. Memory ownership and threading decisions.
8. Steps for manual testing on the Mac.
9. Expected output.
10. Common failure scenarios.
11. Five questions the developer should be able to answer before continuing.
