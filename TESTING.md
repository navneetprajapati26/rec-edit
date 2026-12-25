# FrameCast Phase 8 — Comprehensive Testing & Acceptance Guide

Clearly distinguishes **automated checks executed in this environment** from **manual hardware/browser checks pending on real devices**.

## 1. Automated Checks Executed

| Check | Command | Status |
| --- | --- | --- |
| Pigeon codegen (Dart + Swift + Kotlin) | `fvm dart run pigeon --input pigeons/recorder.dart` | Executed — see final report |
| Static analysis | `fvm flutter analyze --no-pub` | Executed — 0 issues |
| Flutter unit & responsive widget tests (31 tests across 10 viewports) | `fvm flutter test --no-pub` | Executed — 31/31 passed |
| Standalone Dart MCP bridge test (origin, auth, pairing, tools/list, tools/call + image) | `fvm dart run tools/framecast_mcp_bridge/test/bridge_test.dart` | Executed — passed |
| Flutter Web release build + Wasm dry run | `fvm flutter build web --release --no-pub` | Executed — passed (Wasm dry run succeeded) |
| macOS release build | `fvm flutter build macos --release --no-pub` | Executed — see final report |
| Android debug/release APK builds | `fvm flutter build apk --debug --no-pub` / `--release` | Executed — see final report |

## 2. Manual Real-World Scenarios (Pending Hardware Verification)

### A. Web Recording Test (Desktop Chrome / Edge)
1. Serve `build/web` over `localhost` or HTTPS and open in desktop Chrome.
2. Open **New Recording → Sources** and grant camera and microphone permissions.
3. Select camera, microphone, and **Browser picker (Screen / Window / Tab)**.
4. Start live preview and confirm the browser screen picker opens (entire display recommended).
5. Click **Record**.
6. Switch to another browser tab, open Android Studio / VS Code, and minimize Chrome.
7. Continue speaking and writing code for 2–3 minutes.
8. Return to FrameCast and click **Stop recording**.
9. Verify screen, camera, and microphone sources saved in OPFS/IndexedDB.
10. Verify audio-video synchronization across the recording.
11. Refresh the browser tab and confirm the project restores from persistent browser storage.
12. Modify layout (resize webcam, change corner radius/background), run **Remove Silence**, and apply cuts.
13. Click **Export** and verify genuine MP4 (H.264/AAC via WebCodecs) or labeled WebM fallback downloads and plays externally in QuickTime/VLC.

### B. Android Recording Test
1. Install the built APK on a physical Android 12–15 device.
2. Launch FrameCast, verify the compact CapCut-inspired mobile Library screen renders cleanly.
3. Tap **Record → Sources** and grant Camera, Microphone, Notifications, and Screen Capture (`MediaProjection`) consent.
4. Start preview and tap **Record**.
5. Swipe Home and open another application; confirm the ongoing foreground notification (`FrameCast is recording`) updates elapsed duration and exposes **Stop**.
6. Return to FrameCast and tap **Stop recording**.
7. Verify `screen.mp4`, `camera.mp4`, and `microphone.m4a` exist under app-specific `FrameCast/Projects/<id>/Media/`.
8. Edit layout and cuts in the mobile Editor using contextual bottom sheets.
9. Export MP4 and confirm the video appears in Gallery under `Movies/FrameCast`.

### C. Cross-Platform Portable Project Test
1. Record a layered tutorial on macOS.
2. Export its portable metadata manifest (`PortableProjectManifest` v2 JSON with relative `Media/...` references).
3. Verify editing decisions, layout coordinates, and track offsets stay resolution-independent across macOS, Web, and Android.

### D. Web MCP Bridge Test
1. Start the standalone local Dart bridge:
   ```sh
   dart run tools/framecast_mcp_bridge/bin/framecast_mcp_bridge.dart
   ```
2. Copy the printed one-time pairing code and Bearer token.
3. Open FrameCast Web → **MCP Integration**, confirm `ws://127.0.0.1:8788/ws`, paste the pairing code, and click **Pair with bridge**.
4. Connect a compatible MCP client to `http://127.0.0.1:8788/mcp` with `Authorization: Bearer <token>` (or run the bridge with `--stdio`).
5. Call `tools/list`, `get_active_project`, `get_video_frame`, `get_timeline_screenshot`, `analyze_silence`, and layout edit tools.
6. Confirm returned image blocks display in the client and UI reflects accepted edits immediately.

### E. Long Recording Stability Test (15 & 30 Minutes)
- Record for 15 minutes (then 30 minutes) on macOS, Web Chrome, and Android.
- Monitor memory usage in Activity Monitor / Chrome Task Manager / Android Studio Profiler.
- Confirm incremental chunk writes prevent runaway RAM growth on Web.
- Clap visibly near start and end; verify sync drift remains negligible.
- Verify recovery behavior if a tab/app is interrupted or storage quota approaches limit.

## 3. Responsive Viewports Verified by Automated Tests
- `360×800`, `390×844`, `412×915` (Compact phones)
- `768×1024` (Medium tablet portrait)
- `1024×768` (Expanded tablet landscape)
- `1280×720`, `1366×768`, `1440×900` (Desktop / MacBook)
- `1920×1080`, `2560×1440` (Full HD & QHD large desktop)
