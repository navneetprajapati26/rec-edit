# Build prompt: dynamic multi-track timeline

Status: phases 1 and 2 are built on `feat/dynamic-tracks` (not merged). Next, tell
Claude: "Build phase 3 of docs/TIMELINE_PROMPT.md". Do one phase at a time; each ends
working and tested. The rules as built live in `lib/features/editor/track_model.dart`.

## Goal

Replace the fixed Overlay / Main / Screen / Camera / Audio lanes with tracks the
user creates, names, reorders and deletes. **The top video track is the front of
the picture.** Moving a track up or down changes what covers what, identically in
the preview, playback, stills and export, on Mac and web.

When finished, a user can:

1. Drag Screen above Camera and see the screen cover the camera at once.
2. Drop a video on an existing track and have it play after the clip before it.
3. Drop a video above the tracks to get a new track, in front of everything.
4. Keep any number of video and audio tracks, up to a safety limit.
5. Choose a layout preset, get its frames and empty tracks, and just add videos.

## What is wrong today

| Problem | Where |
| --- | --- |
| The lane list is written in code | `_buildMultiClipTimeline`, `timeline_view.dart` |
| Only five track names are valid | `validClipTracks` in `edit_model.dart` and `Project.swift`; `clipTrack` in `mcp/catalog.dart` |
| Stacking differs by platform: Mac sorts by `zIndex`, then lane; web sorts by lane, then `zIndex` | `EditComposition.swift`; `clipLayers` in `framecast_media.js` |
| Stacking is a number on each clip that grows as clips are added, and the lane order does not show it | `nextClipZIndex`, `edit_model.dart` |
| Existing clips drag sideways only. `moveClip` accepts `targetTrack`, but the UI never passes it, and it is ignored for grouped clips | `_updateClipDrag`; `editor_controller.dart` |
| Append uses the end of the whole timeline, not the end of the track | `addClipFromAsset` |
| The canvas has two boxes, `screen` and `camera`, so other clips cannot be framed on their own | `canvasBoxes`, `activeLayerClipFor`, `layout_controls.dart` |
| A layout preset holds exactly one `screen` and one `camera` frame. It cannot describe three videos and creates no tracks | `builtins`, `edit_model.dart`; `applyClipPreset`, `editor_controller.dart` |

**Root cause:** `clip.track` does four jobs: the lane, the stacking hint, which
stream to read from a recording (`asset.tracks[clip.track]`,
`webTrackFiles[clip.track]`), and the default frame. Separate these first. If only
the lane list is made dynamic, moving a camera clip to another track would make it
show the screen recording.

## Data model (schema v3)

Add `tracks` to the project and to every edit/undo snapshot. List order is display
order, top to bottom.

```json
{ "id": "uuid", "kind": "video | audio", "name": "Camera", "color": "8B5CF6",
  "locked": false, "hidden": false, "muted": false, "solo": false,
  "syncLock": true, "height": 56, "frame": null }
```

Clip changes:

- `trackId` replaces `track`.
- `sourceRole` (`screen | camera | audio | video`) says which stream of the asset
  to read. It never changes when a clip changes track.
- `zIndex` is removed. Position in `tracks` is the only stacking order.
- A video track may have a `frame` (the existing layer style: position, size, corners,
  fit). A clip uses its own `layerOverride` if set, else its track's `frame`, else
  the full canvas. This replaces the fixed `layout.screen` and `layout.camera`.

Rules, enforced equally in Dart, Swift and the web engine:

- Clips on one track never overlap. Gaps are allowed and show the track below.
- Video clips live on video tracks and audio clips on audio tracks. Video tracks
  are listed above audio tracks. Audio order does not affect sound.
- Every `trackId` exists. Track ids are unique. Empty tracks are valid.
- Safety limit: 50 tracks, one named constant per language, with a clear error.
- `hidden` and `muted` affect preview and export. `solo` does too, and the export
  dialog says so when a track is soloed. `locked`, `height` and `color` are
  editor-only.

What may stay fixed: the two track kinds, the four source roles and safety limits.
No code may branch on a track's name or position to decide behaviour.

### Migration from v2

- Build tracks from the lanes that hold clips; keep the names Overlay, Main,
  Screen, Camera and Audio as ordinary editable names.
- **The picture must not change.** Use the Mac order (`zIndex`, then lane) as the
  reference. If clips of one lane sit both in front of and behind another lane's
  overlapping clips, split that lane into the fewest extra tracks.
- Web projects with hand-changed `zIndex` may look different on web, because web
  ignored it across lanes. State this in `docs/HISTORY.md`.
- Migrate `visualClips`, v0 and v1 projects, and flattened movies too. Layer
  controls stay disabled for flattened movies.
- Never touch media files. The existing one-time backup covers only v0 and v1
  projects (`v1-before-v2.json`, `ProjectStorageService.swift`). Add the same for v2
  to v3, on Mac and web, before the first v3 save.
- Older builds must refuse a v3 project instead of damaging it. The Mac already
  does ("Unsupported project schema"); check the same path on web.
- Use deterministic ids, so Dart, Swift and web give the same result.

## Layout presets are templates

A preset is a starting point, never a limit. Applying one sets up frames and tracks;
after that they are ordinary tracks the user can change, add to, reorder or delete.
The project does not stay tied to the preset.

A preset stores the canvas (size and background) and a list of slots, top to bottom:

```json
{ "name": "Camera", "kind": "video", "suggestedRole": "camera", "frame": { } }
```

- **Any number of slots.** Convert the built-in presets and the user's saved ones: each
  visible `screen` or `camera` frame becomes a slot, and hidden ones create none.
  "YouTube Tutorial" stays the default with the same frames, now as Camera and
  Screen video tracks plus a Microphone audio track. The camera slot is on top.
- **Empty project:** applying a preset sets the canvas and creates one empty track per
  slot. Each empty slot shows a dashed, named box in the preview ("Drop a video here").
  Boxes are never exported and never appear in stills.
- **Adding a video:** drop it on a slot's box or its track. It takes that track's frame
  with no manual sizing, and the next video on the track plays after it in the same
  frame. Any video fits any slot; `suggestedRole` only decides where a recording's
  screen and camera go automatically.
- **Project with clips:** match slots to tracks by `suggestedRole` and the clips'
  `sourceRole`, then by stack order. Create tracks for unmatched slots and leave extra
  tracks as they are. Never delete, move, trim or restack a clip.
- Frames set by hand on a clip are kept. A "Use track frame" command clears them, for
  one clip or a whole track. Applying a preset offers the same as an unticked option.
- Applying to a project with clips keeps its canvas size and scales the frames, as
  today. An option also changes the canvas to the preset's size.
- **Save as preset** stores the current tracks, order and frames as slots, no media.
- Applying a preset is one undo step.

Migration: existing clip frames stay as they are, so old projects look the same. A
track whose clips have no frame of their own gets the matching old layout frame.

## Rendering

- Put the ordering rule in one function per engine and test all three against the
  same fixture: JSON projects with the expected back-to-front clip ids at given
  times.
- Mac: replace `trackPriority` and both `zIndex` sorts in `EditComposition.swift`.
  Keep packing clips into shared composition tracks: AVFoundation track count must
  not follow the number of user tracks.
- Web: replace the `order` map in `clipLayers`. Preview, samples and both export
  paths already share it; keep it so.
- Reordering, hiding or muting a track must not reload media.
- Android shows that multi-track editing is unavailable. Do not claim support.

## Editing behaviour

**Tracks**

- Header: drag handle, name (double-click to rename), lock, hide or mute, solo.
  Menu: add above, add below, duplicate, delete, delete empty tracks, sync lock.
- Drag a header to reorder, with an insertion line. Also offer Move up / Move down
  in the menu and by keyboard, so dragging is never the only way.
- Deleting a track with clips asks first and is one undo step. Media stays in Assets.
- Track height is adjustable. The track area scrolls vertically; headers and the
  time ruler stay in place.

**Clips**

- Drag in both directions. Changing track keeps the time unless the user moves it.
- Dropping above the top track, below the last one, or on the line between two
  tracks creates a track there.
- Appending to a track goes to the end of **that track**.
- Dropping on an occupied place never destroys anything: insert before or after the
  nearest clip and push later clips right. Holding ⌥ (Alt) overwrites instead.
- Linked clips (screen, camera, mic from one take) keep their timing together.
  Vertical moves affect only the dragged clip, so a camera can change track while
  staying in sync. Unlink and relink are explicit commands.
- Show a ghost at the landing place, and a plain reason when a drop is refused.
  Today an invalid drag silently does nothing.
- Locked tracks refuse every edit, including ripple, and the message names the track.

**Ripple and sync**

- Insert and ripple delete shift later clips on the edited track and on every
  unlocked track with `syncLock` on. This keeps camera, screen and voice aligned.
- A clip crossing the insertion point on a sync-locked track is split there.
- If a locked track would lose sync, stop and say so before changing anything.
- Plain Delete leaves a gap. ⇧Delete closes it.

**Trim and precision**

- Keep the current edge trim and split. Add ripple trim and roll (the cut between
  two neighbours). Add slip (change the content, keep the position).
- Snap to clip edges on all tracks, playhead, markers and in/out points. Keep the
  toggle; a held key suspends it. Keep frame-accurate times.

**Selection and keyboard**

- Marquee selection across tracks, "select everything after here", select all on a
  track, copy, paste and duplicate onto the selected track.
- Extend the shortcuts in `editor_screen.dart`; do not reassign existing ones. List
  them all in one help sheet.

**Canvas**

- Every visible clip under the playhead has its own frame box. A click picks the
  front one; repeated clicks go deeper. Resizing a clip changes that clip only; an
  "Apply to track" command makes it the track's frame.

Every command is one undo step, including a complete drag.

## MCP

- Add tools to list, add, update, reorder and delete tracks, following the existing
  preview, revision and one-step undo rules. No new raw media access.
- `apply_layout_preset` and the preset tools use slots, with the same rules as the UI.
- Clip tools take `trackId`. For one release, accept an old `track` name when
  exactly one track matches; otherwise return a clear error. `zIndex` input returns
  an error that points to track reordering.
- Update `catalog.dart`, `plans.dart`, `clip_prompt.dart` and `inspection.dart`, then
  regenerate `MCP_TOOLS.md`.

## Phases

| Phase | Delivers | Done when |
| --- | --- | --- |
| 1. Model | Schema v3 with track frames, migration, one stacking rule in both engines, MCP track fields; the UI looks the same | Migrated projects render as before on Mac; the shared ordering fixture passes in Dart, Swift and web |
| 2. Tracks | Dynamic headers, add, rename, reorder, delete, lock, hide, mute, solo, track heights; presets that create tracks and frames | Dragging Screen above Camera changes preview and export on Mac and web; a preset on an empty project creates its tracks; undo restores both |
| 3. Clips | Two-way dragging, new track on drop, insert and overwrite, append per track, linked clips, a canvas box per clip, dropping onto preset slots | The five user outcomes in Goal all work |
| 4. Precision | Sync lock, ripple, roll, slip, marquee, copy and paste, shortcuts sheet | A three-track recording stays in sync after inserts and ripple deletes |

Phases 1 and 2 give the reordering and preset templates that were asked for. Transitions, keyframes, speed
changes, nested timelines and colour tools are outside this work.

## Checks for every phase

- Dart, web engine and Mac tests from `AGENTS.md`; the bridge test when MCP changes.
- Cases: empty project, one clip, 50 tracks, 500 clips, all tracks hidden, locked
  target, a preset with three video slots, a preset applied over existing clips, a gap
  over a lower track, clips that touch exactly, flattened movie, undo
  and redo of each command, save and reopen.
- Export a real three-track project on Mac and web and compare a frame with the
  preview, before and after reordering tracks.
- With 20 tracks and 200 clips, scrolling and dragging stay smooth. Build only
  visible clips. Record the measured frame times; do not just call it smooth.
- `rg "'overlay'|zIndex|trackPriority|validClipTracks" lib web macos/Runner` finds
  only migration and legacy MCP input code (and unrelated CSS `zIndex`).
- Update `DEVELOPMENT.md`, `docs/HISTORY.md` and, per phase, `docs/PHASE_HANDOFF.md`
  steps. Work on a branch: a push to `master` releases the web app.

## Research behind these choices

| Choice | Source |
| --- | --- |
| Track order is stacking order; higher tracks cover lower ones; drag the name to reorder; drop on empty space or insert above/below to add a track; lock, hide, solo, track height | [Camtasia timeline](https://www.techsmith.com/learn/tutorials/camtasia/video-editing/) |
| Gaps are transparent, so lower tracks show through | [OpenTimelineIO structure](https://opentimelineio.readthedocs.io/en/v0.15/tutorials/otio-timeline-structure.html) |
| Snapping and gap closing are separate switches; overlays sit above the main track, audio below; lock finished tracks before ripple edits | [CapCut desktop guide](https://www.capcut.com/resource/capcut-desktop-tutorial) |
| Inserting media moves its neighbours to make room | [Final Cut Pro magnetic timeline](https://support.apple.com/guide/final-cut-pro/verb8fcfc133/mac) |
| Sync lock decides which other tracks move on insert and ripple edits | [Premiere sync lock](https://helpx.adobe.com/ca/premiere/desktop/edit-projects/change-clip-sequence/sync-lock-to-prevent-changes.html) (search summary only; the page refused a direct read) |
| Ripple, roll and slip as the trim set | [Videomaker on Resolve trimming](https://www.videomaker.com/how-to/editing/editing-technique/how-to-use-the-trim-tool-in-blackmagic-davinci-resolve/) (search summary only) |

Our own decisions, not copied from a source: presets as track templates, inserting by default on an occupied
drop, ⌥ to overwrite, moving only the dragged clip vertically, and all limits.
