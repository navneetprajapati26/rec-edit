# Multi-MCP Workflow: Camera-Only Recording + AI Visual Sync

FrameCast stays strictly local and includes **no embedded AI generation**. To turn a scripted camera-only recording into a polished tutorial with synchronized B-roll or diagrams, an external AI agent orchestrates two separate MCP servers:

1. **FrameCast MCP** — reads the project script, runs local on-device speech analysis, extracts narration beats and bounded `source: "webcam"` frames, accepts chunked MP4/MOV/M4V uploads, proposes/applies visual track placements with single-step undo, samples composite sync previews, and exports MP4.
2. **External Video / Animation Generation MCP server** — runs outside FrameCast (your choice of local or remote tool) to generate MP4 clips from narration beats, script context, and optional camera cue frames.

---

## Sequence Diagram

```mermaid
sequenceDiagram
    participant Agent as External AI Agent
    participant FC as FrameCast MCP (Loopback)
    participant Gen as External Visual Generator MCP

    Agent->>FC: get_project_script(projectId)
    FC-->>Agent: script text, wordCount, revision

    Agent->>FC: analyze_speech(projectId)
    FC-->>Agent: operationId (state: running)
    loop Until completed
        Agent->>FC: get_operation_status(projectId, operationId)
        FC-->>Agent: progress / completed
    end

    Agent->>FC: get_narration_segments(projectId, includeScriptAlignment: true, includeEnergy: true)
    FC-->>Agent: beats[] with source/edited ms, pause durations, webcamSampleHint

    Agent->>FC: get_video_frame(projectId, source: "webcam", timestampMs)
    FC-->>Agent: bounded JPEG/PNG webcam frame (ImageContent)

    Agent->>Gen: generate_clip(prompt, durationMs, style/camera cues)
    Gen-->>Agent: MP4 bytes (kept outside FrameCast)

    Agent->>FC: begin_visual_upload(projectId, "video/mp4", expectedBytes, label)
    FC-->>Agent: uploadId, maxChunkBytes: 65536
    loop Every <= 64 KB decoded chunk
        Agent->>FC: append_visual_chunk(projectId, uploadId, offset, dataBase64)
        FC-->>Agent: bytesWritten
    end
    Agent->>FC: commit_visual_upload(projectId, uploadId, origin: "ai_generated", prompt, transcriptRef)
    FC-->>Agent: clipId, clip (relativeMediaPath only)

    Agent->>FC: propose_visual_plan(projectId, clips[], previewOnly: true, revision)
    FC-->>Agent: proposalId, proposedClips[]
    Note over Agent,FC: Review draft before mutating the timeline

    Agent->>FC: apply_edit_plan(projectId, proposalId)
    FC-->>Agent: revision (committed in one undo step)

    Agent->>FC: get_sync_preview(projectId, paddingMs: 250, maximumWidth: 640)
    FC-->>Agent: up to 12 composite frames around clip boundaries

    Agent->>FC: export_video(projectId)
    FC-->>Agent: export status (local macOS save panel)
```

---

## Chunk Size Guidance

FrameCast's loopback MCP HTTP endpoint enforces a **128 KB request body cap**. Base64 encoding expands raw bytes by ~33%, so size uploads as follows:

| Tool | Max raw bytes | Max base64 length | When to use |
| --- | --- | --- | --- |
| `import_visual_clip` | **48 KB** (`49,152` bytes) | `65,536` chars | Tiny clips, short animated badges, single-call convenience. |
| `append_visual_chunk` | **64 KB** (`65,536` bytes) per chunk | `87,384` chars | All normal MP4/MOV/M4V clips up to **50 MB** (`52,428,800` bytes). |

Always call `abort_visual_upload` if generation or transfer fails mid-stream so temporary files are discarded immediately.

Accepted MIME types: `video/mp4`, `video/quicktime`, `video/x-m4v`.

---

## Sync & Placement Rules

- **Timebase**: `visualClips` are placed using **source milliseconds** (`timelineStartMs`, `timelineEndMs`). `get_sync_preview` maps boundaries (`timelineStartMs - paddingMs`, midpoint, `timelineEndMs + paddingMs`) into **edited milliseconds** so frames reflect your current trims and cuts.
- **No overlaps**: The visual track is a single non-overlapping layer. `propose_visual_plan` validates all clips atomically before saving a draft or mutating state.
- **Non-destructive removal**: `remove_visual_clip` removes the clip placement from the timeline edit while preserving the underlying media asset under `Media/Visuals/`.
- **Single-step undo**: Applying `place_visual_clip`, `update_visual_clip`, `remove_visual_clip`, or `propose_visual_plan` (with `previewOnly: false`, or via `apply_edit_plan`) commits exactly one undo step and triggers autosave.
- **Bounded visual verification**: `get_sync_preview` returns at most **12 composite frames** per call. Filter by `clipId` when reviewing projects with many clips.

---

## Security Rules

- **Loopback only**: FrameCast MCP binds exclusively to `127.0.0.1` and stays **off by default**.
- **Authenticated & Origin-checked**: Every request requires the Keychain-backed Bearer token and passes `Origin` validation.
- **Project-scoped uploads & clips**: `uploadId` and staged `clipId` values are bound to the owning `projectId`. Cross-project references are strictly rejected.
- **No host filesystem paths**: Upload tools accept only bounded base64 payloads. Responses expose only `relativeMediaPath` (e.g., `Media/Visuals/<uuid>.mp4`), never absolute host paths or credentials.
- **No shell commands or deletion**: FrameCast MCP never executes external processes, calls remote APIs, or deletes original recordings or imported clips.
- **Revision guards & previews**: All mutations default to `previewOnly: true` and reject stale `revision` values.

---

## Permission Checklist

Configure permissions in FrameCast's MCP panel before running the workflow:

| Right | Default | Needed for |
| --- | --- | --- |
| Read project information | Allowed | `get_project_script`, `list_visual_clips` |
| Create proposals | Allowed | `previewOnly: true` calls (`place_visual_clip`, `update_visual_clip`, `remove_visual_clip`, `propose_visual_plan`) |
| Analyze speech and transcripts | Ask | `analyze_speech`, `get_transcript`, `get_narration_segments`, speech `get_operation_status` |
| Extract images | Ask | `get_video_frame`, `get_sync_preview` |
| Webcam content | Ask | `source: "webcam"` frames and composites when a camera track is present |
| Import & sync generated visual clips | Ask (off by default) | `begin_visual_upload`, `append_visual_chunk`, `commit_visual_upload`, `abort_visual_upload`, `import_visual_clip`, and applying (`previewOnly: false` / `apply_edit_plan`) visual mutations |
| Export video | Ask | `export_video` (still requires local save panel) |
