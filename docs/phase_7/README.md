# Phase 7 · Desktop editing and MCP

## Read the code in this order

1. Start at `lib/main.dart` and `lib/core/theme/desktop.dart`. The shared theme, compact panel bars, borders and draggable dividers give the library, studio and editor a consistent desktop density. The library screen and workspace coordinate project selection, favorites, preferences and presets. Studio owns the live monitor and device controls. Open New Recording before using remote recording actions. Starting preview or recording requires local approval.
2. In `lib/features/editor`, follow `editor_screen.dart` into `panels.dart` and `workbench.dart`. Workbench holds view options. Preferences remember panel sizes, visibility and workspace. These do not change recorded pixels. The Riverpod integration references the same EditorController that Flutter observes.
3. Follow `layout_controls.dart` and `commands.dart`. The stored origin is top left in canvas pixels. Subtract the displayed canvas origin, then divide by the displayed scale to map pointer positions into canvas space. A 20-point drag at half scale moves 40 canvas pixels. Normalized coordinates use the corresponding full axis, percent values use one hundredth of that axis. Alignment uses the remaining width and height after subtracting the layer size. A square camera at bottom right uses x = canvas width − side − margin and y = canvas height − side − margin. Match the bottom of the screen with that same margin. Use fit for code and fill for the camera. Core Image uses a bottom-left origin, so the renderer accounts for the layer height when flipping y.
4. `edit_model.dart` maps retained half-open source intervals onto contiguous edited time. Removing [2000,4000) makes edited 2000 correspond to source 4000. `timeline_view.dart` converts horizontal offset and scroll into elapsed time using pixels per millisecond. FrameGrid rounds from absolute frame indices to avoid accumulated drift. Linked picture and microphone tracks share cuts. The timeline draws visible thumbnails and waveform samples, with markers anchored to source positions. Use M to add a marker, I/O for selection and frame stepping for precision.
5. `export_dialog.dart` and Workbench use the same export estimates and job configuration. The shorter dimension determines resolution. `MovieExport.swift` renders the selected range or all retained spans, optionally omitting audio. File selection stays in the macOS save panel.

## From MCP to Swift

Follow `lib/features/mcp/data/server.dart` through `integration.dart`, `control.dart`, `inspect.dart` and `plans.dart` in `lib/features/mcp/application/`. The local HTTP transport dispatches SDK tools and resources through the same schema validation and authorization checks. Connect using the [HTTP or stdio instructions](../phase_6/README.md). Use the current port and a freshly generated token. Keep tokens out of source files and logs. A client may send images to its provider. Grant only the permissions needed for that session.

Read get_available_capabilities, then get_active_project. Inspect the revision, timeline and current layout before editing. The [registry](../../MCP_TOOLS.md) is generated from tools.dart and catalog.dart. Try the [15 practical prompts](../../MCP_EXAMPLES.md). Settings can test protocol initialization locally. Verify the actual connection separately with the client.

For a frame request, `editor/application/inspection.dart` maps time and sends a bounded list of timestamps plus edit metadata through generated Pigeon types. Regenerate using `fvm dart run tool/pigeon.dart`. On macOS follow `Media/Editing/ProjectBridge.swift` to `FrameSampler.swift`. Swift's actor isolates shared sampler state. The async AVAssetImageGenerator call suspends while decoding. A defer block cancels pending generation when the method exits. Short-lived Core Graphics objects stay inside an autorelease pool. Live video continues through Flutter Texture. Only requested compressed stills or numeric measurements cross this inspection bridge.

Raw track selection uses stored AV track IDs and transforms. Composites reuse EditComposition and `Media/Composition/LayerRenderer.swift` for crop, opacity and masks. The cached key includes the source identity, modification date, edit and sampling parameters. Requested and decoded timestamps may differ by a frame. The server returns structured metadata, JSON text and separate PNG/JPEG image blocks. Timeline and editor images are rendered diagrams built from real project data, decoded frames and waveform values. They cannot show OS dialogs or pixel-exact application chrome.

## Transactions and limits

Use update_layout for screen, webcam and canvas changes together. See the batch in MCP_EXAMPLES.md. An edit plan works on a copy, checks permissions, validates bounds and verifies the revision before committing. Apply creates one undo entry. Native update and storage errors trigger rollback. A maximum of 12 transient drafts is kept per editor. A named snapshot saves edit and export settings in local project-keyed preferences, up to 50 per project. It does not duplicate footage. Restoring applies edit history and reinstates export configuration. Keep a separate backup of your media.

Sampling is limited to 24 stills and 24 MiB of compressed payload per native request. The native cache has cost and count limits of 16 MiB and 40 entries. Thumbnail generation permits two workers and targets 160 disk tiles per project. Visual analysis uses up to 240 downsampled frames, comparing mean absolute grayscale differences. A static image can still represent useful work. Inspect the samples before approving cuts. There is no semantic activity classifier.

Older projects can lack initial layout metadata. Original composites then fall back to the tutorial layout. Flattened files cannot recover separate layers. Rotation, anchor adjustment, shadows and layer reordering are outside the implemented controls. Client image display depends on MCP image support.

## Check on a Mac

- Open an existing layered project, resize both dividers, relaunch and check persistence. Drag the camera and inspect get_current_layout. A remote update should move the same inspector selection and preview after acceptance.
- Record a fresh tutorial. Check device switching, startup prompts, synchronization and playback. Record for 15 minutes and use Activity Monitor during playback, sampling and export. Check memory growth and responsiveness.
- Compare a known source frame, preview, MCP composite and exported MP4 at corresponding timestamps around a cut. Verify the legacy flattened path, save cancellation and reopening a snapshot. Check that the source movie remains unchanged.
- For denied requests, check token, project scope and individual permissions. For stale edits, refresh the revision. For missing waveform data, wait for preparation and verify the microphone track. Reduce image count or dimensions if the byte limit is reached. If the editor reports busy, let the current transaction finish.

## Review questions

1. Why does a canvas drag need inverse scaling?
2. How does edited time map to source time at a cut?
3. Why can two different edits at the same timestamp require separate cache entries?
4. Which permission protects camera pixels in a composite?
5. Why must a batch recheck its revision after waiting for local approval?
