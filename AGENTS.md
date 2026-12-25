# FrameCast development instructions

FrameCast is a local macOS application for recording YouTube tutorials. Its developer is experienced in Flutter and is learning Swift, Pigeon and native macOS multimedia. Teach through small, working increments.

## Product and layout

Capture one selected display or application window, a webcam and microphone audio. Show the live combined image, record it with synchronized sound, play it back, trim the beginning and end, remove unwanted middle segments and export the retained material as MP4.

Use the 1920 × 1080 YouTube Tutorial layout by default. Place the screen at (6, 8) in a 1632 × 1064 aspect-fit box and the camera at (1646, 810) in a 262 × 262 aspect-fill box. Use a #0D1721 canvas and 32-pixel rounded corners. Support independent layout changes, preset snapshots, alternate aspect ratios, backgrounds and non-destructive timeline and microphone edits.

Preserve original recordings, including legacy flattened movies. Keep flattened projects editable for timeline, audio and export, with independent layer controls disabled. Store versioned project metadata atomically with a previous valid backup. Changing libraries must preserve registered locations. Require explicit confirmation for permanent deletion from Trash. Validate exports before replacing any destination.

## Architecture

- Build the application UI in Flutter and manage UI state with Riverpod.
- Use generated Pigeon Dart and Swift interfaces for commands, identifiers, metadata, state and errors. Keep raw frames native.
- Implement media processing in Swift. Use ScreenCaptureKit for screen or window capture and AVFoundation for camera and microphone capture.
- Use a common host timeline and one AVAssetWriter MOV with independent screen, camera and microphone tracks. Keep live preview native with Flutter Texture.
- Share Core Image layout rendering between recording preview, editor playback and MP4 output. Use AVMutableComposition for synchronized retained ranges, AVPlayer with video output for editor textures and AVAssetReader/AVAssetWriter for controlled MP4 export.
- Keep project data in Application Support or a user-authorized library with security-scoped bookmarks. Preserve the recording marker and recovery paths. Flush pending edits on exit.
- Exclude FFmpeg, third-party screen recording packages, remote backends, cloud services and embedded AI generation. Keep the optional local MCP interface off by default. Bind only to loopback, authenticate via Keychain-backed credentials, validate Origin, scope tools to permitted projects and ask before applying changes unless automatic application is explicitly enabled.
- Keep silence detection local and incremental. Share the UI editor, revision checks and one-step undo path with MCP. Never expose raw media, unrestricted paths, deletion, commands or credentials to clients. Treat proposals as temporary until accepted.
- For Phase 7, allow only bounded, permission-checked encoded stills and derived analysis results. Keep live textures and full media native. Update the MCP registry and regenerate MCP_TOOLS.md with `fvm dart run tool/document_mcp.dart` when tool contracts change.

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


## Cross-platform additions (Phase 8)

- Keep platform-specific imports (`dart:io`, `dart:js_interop`) strictly behind conditional imports under `lib/core/platform/` and `lib/features/mcp/`. Never scatter `Platform.isMacOS` or `dart:io` across UI widgets.
- Use `package:material_ui/material_ui.dart` for Material widgets in Flutter 3.50+.
- Run `fvm dart run pigeon --input pigeons/recorder.dart` whenever `pigeons/recorder.dart` changes; it now generates Dart, Swift (`macos/Runner/Recorder.g.swift`), and Kotlin (`android/app/src/main/kotlin/com/example/sr_tool/Recorder.g.kt`).
- Keep Web recording independent of Flutter UI frames and `requestAnimationFrame`. Never claim WebM is MP4; use WebCodecs + `web/framecast_mp4.js` for MP4 and label fallbacks as `.webm`.
- Standalone local Dart MCP bridge lives at `tools/framecast_mcp_bridge/` and remains loopback-only with explicit pairing codes and Bearer token auth.
