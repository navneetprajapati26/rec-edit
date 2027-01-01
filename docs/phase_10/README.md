# Phase 10 · Multi-Clip Projects, Asset Pool & AI Clip Prompt Workflow

Phase 10 promotes RECedit from a single-recording editor into a **Project-as-Container** multi-clip studio backed by **Schema v2**, while preserving 100% lossless backward compatibility with legacy v0/v1 recordings and flattened movies.

Everything remains **100% local**: no FFmpeg, no third-party screen recording packages, no cloud/remote backends, and no embedded AI generation.

---

## 1. Schema v2 Overview (Project-as-Container)

Each project folder under Application Support (or a user-authorized library) now stores a Schema v2 `project.json` containing three synchronized top-level collections alongside existing metadata (`id`, `name`, `edit`, `script`, `duration`, `editedDuration`, etc.):

- **`assets[]` (`ProjectAsset`)** — The project's reusable media pool.
  - `kind`: `screen_camera` | `screen_only` | `camera_only` | `ai_video` | `ai_placeholder` | `imported_video` | `flattened_legacy`
  - `origin`: `recorded` | `ai_generated` | `imported` | `placeholder`
  - `relativeMediaPath`: Strictly validated relative path inside `Media/` (for example `Media/sources.mov`, `Media/Visuals/<uuid>.mp4`, or `Media/Assets/<uuid>.mp4`), or `null` when `kind == "ai_placeholder"`. Raw absolute host paths are never persisted or exposed over MCP.
  - `mediaDurationMs`, `width`, `height`, `fps`, `audioRate`, `channels`, `tracks` (per-role `trackID` and `offsetSec`), `createdAt`, and optional bounded `metadata` (`prompt`, `scriptBeatRef`, `transcriptRef`, `captureMode`, `initialLayout`).
- **`clips[]` (`TimelineClip`)** — Non-destructive placements referencing `assets[]`.
  - `id`, `assetId`, `track` (`main` | `screen` | `camera` | `overlay` | `audio`)
  - `sourceStartMs`, `sourceEndMs` (bounded to `[0, asset.mediaDurationMs]`)
  - `timelineStartMs`, `timelineEndMs` (`timelineEndMs - timelineStartMs <= sourceEndMs - sourceStartMs`)
  - `label`, `groupId`, `muted`, `volume`, `fitMode` (`fit` | `fill`), optional `layerOverride`, `zIndex`, and `placeholder` flag.
- **`groups[]` (`ClipGroup`)** — Linked clusters of clips that move, split, duplicate, or delete together.
  - `id`, `name`, `clipIds` (must reciprocally match each member clip's `groupId`), optional hex `color`, `createdAt`.

### Lossless v0 / v1 → v2 Migration

When opening a legacy v0 or v1 project:
1. Before writing Schema v2 metadata, native storage saves a one-time backup to **`Backups/v1-before-v2.json`**.
2. Existing media files (`Media/sources.mov`, `Media/Visuals/*`) are **never rewritten or moved**.
3. `migrateProjectToV2` (implemented identically in Swift and Dart using deterministic JS/Web-safe FNV-1a UUIDs) converts:
   - The primary recording into a `ProjectAsset` (`screen_camera`, `screen_only`, `camera_only`, or `flattened_legacy`).
   - Each retained range in `edit.ranges` into track clips (`screen`, `camera`, `audio`, or `main`) linked by a `ClipGroup` when multiple tracks exist.
   - Any legacy `edit.visualClips` entries into `ai_video` / `imported_video` assets and `overlay` timeline clips mapped onto edited milliseconds.
4. `validateV2State` runs before saving or committing any edit in Dart and Swift to guarantee referential integrity, non-overlapping same-track clips, reciprocal group links, bounded metadata, and path safety.

---

## 2. Multi-Clip Dynamic Timeline & Grouping

- **Independent Tracks**: `main`, `screen`, `camera`, `overlay`, and `audio` tracks prevent overlaps within the same track while allowing multi-track compositing ordered by `zIndex`.
- **Single-Step Undo**: Both UI actions and MCP mutations update `assets`, `clips`, and `groups` through `EditorController.change(...)`, so complex actions (such as splitting a 3-track group or adding a screen+camera+audio take) revert in **one undo step**.
- **Non-Destructive Clip Removal**: Deleting a clip from the timeline removes its entry from `clips[]` (and prunes any empty group) while **preserving its backing asset inside `assets[]`** so it can be re-placed later.
- **Asset Pool Protection**: Deleting an asset from disk is blocked while any timeline clip still references it (`usedCount > 0`).
- **Empty Project Containers**: Users can create an empty Schema v2 project container first, add AI placeholders or import media, and record new takes directly into the container's asset pool.

---

## 3. Copy AI Prompt → Local MCP Workflow

Phase 10 connects RECedit's clip inspector and asset pool to external AI video assistants via the local loopback MCP server (off by default):

1. **Plan a Beat**: Open a project, optionally create an `ai_placeholder` asset (via UI **Assets** panel or MCP `create_ai_placeholder`) with a label, duration, resolution, prompt, `scriptBeatRef`, and/or `transcriptRef`, and place it on the `overlay` track.
2. **Copy AI Prompt**: In the clip/placeholder prompt workflow (`lib/features/mcp/presentation/widgets/clip_prompt.dart`), copy the structured prompt describing the clip slot, timing, narration context, target aspect ratio, and MCP instructions.
   - **Security note (Bearer token toggle)**: Including the local Bearer token inside a copied prompt is **opt-in**. Always clear your system clipboard after pasting into a trusted local MCP client.
3. **Inspect Context (Read-only, Right `0`)**: The assistant calls:
   - `get_active_project`, `get_project_script`, `get_narration_segments`
   - `list_project_assets`, `list_timeline_clips`, `get_clip_details`, `list_clip_groups`
4. **Upload Generated Clip (Chunked, Right `22` or `21` for staging)**:
   - `begin_visual_upload` → returns `uploadId` and `maxChunkBytes` (`65536`).
   - `append_visual_chunk` → uploads MP4/MOV/M4V bytes in bounded base64 chunks (≤ 64 KB decoded per chunk; ≤ 50 MB total).
   - `commit_asset_upload` → requires Right `22`, validates the staged media file atomically, moves it into `Media/Assets/<uuid>.<ext>`, registers the `ProjectAsset` in Schema v2, and optionally accepts **`replaceClipId`** to swap the asset of an existing placeholder or clip atomically while syncing the active editor!
   - `abort_visual_upload` cleans up any aborted upload session.
5. **Arrange & Group (Preview-First, Right `2` for preview / Right `22` to apply)**:
   - `add_clip_to_timeline`, `move_clip`, `update_clip`, `split_clip`, `remove_clip`, `replace_clip_asset`, `group_clips`, `ungroup_clips`, `update_group`.
   - Every edit tool defaults to **`previewOnly: true`** (returns `proposalId`, `previousClips`/`proposedClips`, and `previousGroups`/`proposedGroups` without mutating state or incrementing `revision`).
   - Supplying `revision` rejects stale edits cleanly.
   - Applying with `previewOnly: false` requires Right `22` and commits in a **single undo step**.
6. **Verify & Save**: Use `get_sync_preview` (bounded composite stills) to verify framing around clip boundaries and `save_project` to flush metadata.

### Right `22` & Security Guarantees

- **Index `22`**: `'Manage project assets, clips & groups'` (rights `0..21` are unchanged and unrenumbered).
- **Default-OFF**: Right `22` starts in **`ask`** mode (NOT in `defaultAllowed`), so every mutation requires explicit user approval or opt-in permission change in MCP Settings.
- **No Raw Paths**: All Phase 10 MCP responses pass through strict field allowlists. Raw host filesystem paths (for example `absolutePath`, `filePath`, `fullPath`, `folder`, `root`) are stripped, and `relativeMediaPath` is validated strictly under `Media/`.
- **No Destructive Operations**: MCP cannot permanently delete media files from disk, execute shell commands, or expose unrequested credentials. `remove_clip` is always non-destructive.
- **Ownership & Loopback Only**: `activeUploads[uploadId]` must belong to the active `projectId`. The HTTP listener binds only to `127.0.0.1`, enforces Origin checks, and authenticates with Keychain-backed Bearer tokens.

---

## 4. Phase 10 MCP Tool Summary (15 New Tools · 190 Total)

| Tool | Category | Permissions (additive to Right `0`) | Default `previewOnly` |
| --- | --- | --- | --- |
| `list_project_assets` | Read | Read (`0`) | N/A |
| `get_clip_details` | Read | Read (`0`) | N/A |
| `list_timeline_clips` | Read | Read (`0`) | N/A |
| `list_clip_groups` | Read | Read (`0`) | N/A |
| `create_ai_placeholder` | Asset | Right `22` | `true` |
| `commit_asset_upload` | Asset | Right `22` | N/A (commits staged upload) |
| `add_clip_to_timeline` | Edit | Right `2` (preview) / `2 + 22` (apply) | `true` |
| `move_clip` | Edit | Right `2` (preview) / `2 + 22` (apply) | `true` |
| `update_clip` | Edit | Right `2` (preview) / `2 + 22` (apply) | `true` |
| `split_clip` | Edit | Right `2` (preview) / `2 + 22` (apply) | `true` |
| `remove_clip` | Edit | Right `2` (preview) / `2 + 22` (apply) | `true` |
| `replace_clip_asset` | Edit | Right `2` (preview) / `2 + 22` (apply) | `true` |
| `group_clips` | Edit | Right `2` (preview) / `2 + 22` (apply) | `true` |
| `ungroup_clips` | Edit | Right `2` (preview) / `2 + 22` (apply) | `true` |
| `update_group` | Edit | Right `2` (preview) / `2 + 22` (apply) | `true` |

`begin_visual_upload`, `append_visual_chunk`, and `abort_visual_upload` now accept either Right `21` or Right `22`. Full generated schemas and examples live in [MCP_TOOLS.md](../../MCP_TOOLS.md).

---

## 5. Cross-Platform Support Matrix

`PlatformCapabilities.supportsMultiClipProjects` reports live engine support:

| Platform | `supportsMultiClipProjects` | Behavior |
| --- | --- | --- |
| **macOS** | `true` | Full native Schema v2 storage (`Backups/v1-before-v2.json`), multi-clip `AVMutableComposition` playback & MP4 export, `VisualUploadService.commitAsAsset`, asset pool, grouping, and live MCP server. |
| **Android** | `false` | Schema v2 Dart/Kotlin Pigeon bindings compile cleanly and pass schema through; live multi-clip native editing/export UI is gated behind `supportsMultiClipProjects`. |
| **Web** | `false` | Schema v2 Dart models and JSON passthrough work cleanly; native multi-clip container backend & embedded MCP server remain unsupported in browser. |

## Post-Review Editor & Asset Enhancements

- **Timeline Pinch-to-Zoom:** Trackpad pinch (`PointerPanZoom*`), two-finger touchscreen pinch, `PointerScaleEvent`, and `Cmd`/`Ctrl` + scroll wheel zoom smoothly around the cursor/midpoint on both v2 and legacy timelines.
- **Select / Done & Group Picker:** Toggle **Select** to pick clips with plain clicks (clicking **Select** again cancels and hides **Done** without grouping; clicking **Done** groups 2+ selected clips in one undo step). An always-visible **Group** button and right-click **Group with…** menu also open a checklist dialog.
- **Per-Clip Visibility (`Hide / Show`):** Available for non-audio clips in the toolbar, right-click menu, and `ClipInspector`, backed directly by `layerOverride.visible`.
- **Frames & Waveforms on Timeline:** Video/image clips render cached frame filmstrips (`getAssetThumbnail`), and audio clips render trimmed, volume-scaled waveforms (`getAssetWaveform` + `ClipWavePainter`).
- **Reusable Color Picker:** `ColorPalettePicker` (`lib/features/editor/presentation/widgets/color_picker.dart`) replaces inline Hex/RGB inputs in canvas/layer controls and group colors with direct swatches plus a custom color dialog (2D HSV spectrum, Hue bar, Hex, and RGB inputs).
- **Per-Clip Framing & Group Conflict Dialog:** `LayerCanvas` and `LayoutControls` bind to `effectivePreviewLayout` so drag handles always match each clip's rendered `layerOverride`. Grouping same-track clips with different positions opens **Resolve Frame Position Conflict** with mini-canvas previews and a *"Keep each clip's own position"* option.
- **Native Asset Video Preview:** `AssetPreviewSession` plays video assets through `AVPlayer` + `PreviewTexture` (60 fps, accurate orientation, synchronized audio, Mute/Volume controls).
- **Static Image Assets (`kind: "image"`):** Import `.png`, `.jpg`, `.jpeg`, or `.webp` topic cards/slides into `Media/Assets/`, preview full-resolution, and drop as 5s default muted static clips (`IMG` badge, stretchable up to 5 minutes) rendered identically in preview and MP4 export via cached `CIImage` layers.
