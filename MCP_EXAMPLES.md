# Editing tutorials through RECedit

Enable MCP in RECedit and connect an image-capable client using [the local setup guide](docs/phase_6/README.md). Start with active-project access. Grant library access only for workflows that need other projects. You can paste these prompts individually.

1. **Browse** — Open the latest ready recording. Request screen frames every 30 seconds in groups of at most 24. Label them with the actual timestamps.
2. **Check one frame** — Show me the current composite at 155000 edited milliseconds. Tell me which source timestamp that maps to.
3. **Review the timeline** — Render the complete timeline with waveform, cuts, markers and playhead. Then show a closer view around the longest cut.
4. **Review pauses** — Analyze silences longer than two seconds. Check the screen before, during and after each. Preserve typing, builds and reading time. Propose cuts for inactive portions and wait for me.
5. **Trim ends** — Preview one plan trimming five seconds from the start and ten from the end. Show the resulting duration before applying.
6. **Adjust the camera** — Scale my webcam by 1.25, make it circular, add a 4 px white border and align it bottom right with a 32 px margin. Show the preview and flag any covered code.
7. **Change colors** — Set the background to #23163B and round both frames to 28 px. Show the proposed composite at the playhead.
8. **Compare designs** — Make three separate preview-only layout proposals. Compare a small square camera, a larger circle and a portrait crop at the same time. Keep my current edit.
9. **Save a preset** — Save the current layout as Flutter Tutorial and make that the default recording preset.
10. **Go vertical** — Preview a 1080 × 1920 canvas with a square webcam centered above my screen. Keep the complete screen visible.
11. **Check a section** — Sample screen activity from 300000 to 480000 edited milliseconds. Show representative frames of the longest low-motion intervals.
12. **Finish a tutorial** — Save a named snapshot. Propose one batch shortening static pauses, resizing my webcam and changing the background. Show the final frame and duration. After approval apply that proposal and export a 1080p H.264 MP4. Wait for the local save panel and report the result.
13. **Undo** — Check whether the last change is our batch. If it is, undo once and show the restored timeline. Otherwise ask me before changing anything.
14. **Compare versions** — Use get_before_after_frame at the playhead. Show the original and edited composites from corresponding source time side by side.
15. **Reuse a layout** — Open my previous recording, preview the saved YouTube preset with conservative pause cuts and prepare export settings. Leave export pending.

## Example batch

Call `execute_edit_plan` with the active ID and revision. Commands see the result of earlier commands. Replace the sample revision and ID first.

```json
{
  "projectId": "example-projectId",
  "revision": 0,
  "previewOnly": true,
  "includeImage": true,
  "commands": [
    {"action":"trim_start","durationMs":5000},
    {"action":"trim_end","durationMs":10000},
    {"action":"update_layout","changes":{
      "canvas":{"backgroundColor":"23163B"},
      "webcam":{"alignment":"bottomRight","margin":32,"cornerRadius":24}
    }}
  ]
}
```

Review the returned image and durations. Pass the projectId and proposalId to `apply_edit_plan` only after review. A stale proposal requires a new preview. Standalone Phase 6 cut tools use `preview_edits` and `apply_edits` instead. See [all tool schemas](MCP_TOOLS.md).

## Scripted camera-only recording + AI visual sync

Use this workflow with a **camera-only** recording and an external video/animation generation MCP server (outside RECedit). See [the multi-MCP workflow guide](docs/phase_9/multi_mcp_workflow.md) for the full sequence diagram and chunking rules.

1. **Read script & inspect speech** — Call `get_project_script`, then `analyze_speech` and poll `get_operation_status` until completed.
2. **Build narration beats** — Call `get_narration_segments` (with `includeScriptAlignment: true`, `includeEnergy: true`) to get source/edited millisecond beats, pauses, and `webcamSampleHint` objects.
3. **Sample camera cues** — Call `get_video_frame` with `source: "webcam"` at key beat timestamps so your external visual generator MCP server can match pacing and tone.
4. **Upload generated MP4 clips** — For clips ≤ 48 KB raw use `import_visual_clip`. For larger clips (up to 50 MB), call `begin_visual_upload`, stream base64 chunks (≤ 64 KB decoded per call) with `append_visual_chunk`, then finalize with `commit_visual_upload` (setting `origin: "ai_generated"`, `prompt`, and `transcriptRef`). No host file paths are accepted.
5. **Preview an atomic placement plan** — Call `propose_visual_plan` with `previewOnly: true` (default) and the current `revision`:

```json
{
  "projectId": "example-projectId",
  "revision": 0,
  "previewOnly": true,
  "clips": [
    {
      "clipId": "example-clipId",
      "timelineStartMs": 1200,
      "timelineEndMs": 4200,
      "fitMode": "fit",
      "muted": true,
      "volume": 0,
      "label": "Intro diagram",
      "transcriptRef": "beat-0"
    }
  ]
}
```

6. **Apply & verify sync** — After approval, apply with `apply_edit_plan` (using the returned `proposalId`) or re-call `propose_visual_plan` with `previewOnly: false` (one undo step). Call `get_sync_preview` to inspect bounded composite frames before, during, and after each clip boundary, then export via `export_video`.

## Voice, music and files from the import folder

The user first chooses an import folder in **Settings → MCP integration** (Mac app).

1. **Speak a text** — `list_voices` with `language: "hi"`, then `create_voice_clip` with the text, a `voiceId` and `placeAtMs`.
2. **Use your own voice audio** — Save it in the import folder, then `import_files` with its relative path, `origin: "ai_generated"` and `placeAtMs`.
3. **Background music** — `import_files` with `volume: 0.15`, `placeAtMs: 0` and `trackName: "Music"`.
4. **Export for YouTube** — `set_export_configuration` with `targetLufs: -14`, and `destination: "folder"` when an export folder is chosen. Then `export_video` and `get_export_progress`.
