# RECedit Phase 6

## Try the local editor first

Open a tutorial and click **Remove Silence**. Choose Balanced, set Minimum silence to 2000 ms and click Analyze. Listen to a highlighted section with its play button. Deselect meaningful pauses. Preview loads the shortened timeline into the player. Restore returns to the saved timeline. Cancel proposal discards the candidate. Apply selected makes one history entry. Use Command-Z to undo and Shift-Command-Z to redo. Save, reopen and export using the normal editor controls.

Analysis works with MCP disabled. A microphone track in an existing recording is sufficient. A connected microphone and new privacy grants are unnecessary. An imported flattened movie uses its existing audio mix, which can contain sound other than speech.

## Connect a client

1. Open Settings → MCP Integration or click the hub icon in the editor. Start the server. The default endpoint is `http://127.0.0.1:8787/mcp`. If the port is occupied, stop, choose a free port and enable again.
2. The open project is in scope. Authorize specific additional projects to discover them from the library. Entire-library access is optional. Trash stays excluded. Close the current editor before opening another recording.
3. **Copy configuration** produces a VS Code configuration with a token prompt. **Copy secret token** places the private bearer credential on the system clipboard. Paste it only into a trusted client's secret prompt and clear the clipboard. Avoid shared clipboard history. Regenerate credentials if exposed, then reconnect clients with the new token.
4. Read, analyze, propose and preview are enabled for authorized projects. Enable **Apply timeline changes** for MCP apply, undo, redo and save. RECedit prompts locally before changing history. Automatic application is a separate opt-in. Server enablement, port, policy and the last 50 activity entries are session-only. The token persists in macOS Keychain.

### Native HTTP client

For VS Code versions supporting HTTP header input substitution, use the following in user MCP configuration. Check the [VS Code configuration reference](https://code.visualstudio.com/docs/agents/reference/mcp-configuration) for your client and harness. Some harnesses cannot supply an input secret to an HTTP header.

```json
{
  "servers": {
    "recedit": {
      "type": "http",
      "url": "http://127.0.0.1:8787/mcp",
      "headers": { "Authorization": "Bearer ${input:recedit-token}" }
    }
  },
  "inputs": [
    {"id":"recedit-token","type":"promptString","description":"RECedit token","password":true}
  ]
}
```

### Stdio client

For a local process client such as VS Code with stdio input variables, adapt the absolute paths in this example. The bridge requires Dart and a running RECedit server. It reads the token from the environment and forwards one newline-delimited JSON-RPC message at a time. Reserve stdout for protocol traffic. Keep tokens out of arguments, source files, logs and shell history.

```json
{
  "servers": {
    "recedit": {
      "type":"stdio",
      "command":"/absolute/path/to/dart",
      "args":["/absolute/path/to/sr_tool/tool/recedit_stdio.dart"],
      "env":{"RECEDIT_TOKEN":"${input:recedit-token}","RECEDIT_PORT":"8787"}
    }
  },
  "inputs":[{"id":"recedit-token","type":"promptString","description":"RECedit token","password":true}]
}
```

An assistant hosted elsewhere cannot reach this Mac's loopback interface directly. Use a trusted client running on this Mac with a compatible transport. RECedit provides no tunnel, public listener or OAuth discovery service. The local client can share tool results, including names and timestamps, with its model according to its own policy. RECedit provides no raw media tool.

## How a request runs

MCP is a protocol for discovering and using tools. A client in the assistant host negotiates capabilities with RECedit's server. JSON-RPC requests have a method, parameters and an ID. Responses use the same ID. Notifications have no ID and receive HTTP 202. Each input schema describes required arguments, types and limits. The registry checks actual arguments before dispatching an operation.

```mermaid
sequenceDiagram
  participant C as Local client
  participant S as Dart MCP server
  participant E as Shared editor
  participant A as Swift analysis
  C->>S: initialize with capabilities
  S-->>C: negotiated version, tools, session ID
  C->>S: notifications/initialized
  C->>S: tools/list
  C->>S: tools/call suggest_silence_cuts
  S->>E: authorize and snapshot revision
  E->>A: Pigeon AudioRequest with retained spans
  S-->>C: operationId
  A-->>E: source quiet sections
  C->>S: get_operation_status
  S-->>C: proposal and edited time mapping
  C->>S: preview_edits
  S->>E: transient AVPlayer composition
  C->>S: apply_edits
  E->>E: check approval, revision and exclusions
  E->>E: one history change and atomic save
```

[Version 0.5.2 of dart_mcp](https://pub.dev/packages/dart_mcp/versions/0.5.2) exposes stream channels and stdio. RECedit adapts each HTTP session to an SDK server with ToolsSupport. It uses the JSON response option of [Streamable HTTP](https://modelcontextprotocol.io/specification/2025-11-25/basic/transports). POST requests carry JSON-RPC. Send Accept for application/json and text/event-stream. Retain Mcp-Session-Id and send the negotiated MCP-Protocol-Version. DELETE closes a session. A standalone SSE listener is optional and GET returns 405. Idle sessions expire after 30 minutes on the next request. There are at most 16 sessions and a 128 KiB request limit.

The adapter checks the numeric loopback Host, an absent or exact same-origin Origin, and the bearer credential on each request. Client names are self-reported labels. Keychain stores 32 random bytes. The server does not rely on the client name for identity. The release sandbox allows an incoming listener. The server binds only IPv4 loopback.

## Tool reference

Times are integer milliseconds with an inclusive start and exclusive end. Use projectId from list_projects or get_active_project. The active editor owns revision numbers for its lifetime. IDs expire with that editor. An operation ID is distinct from a proposal ID and from an HTTP session ID.

| Tools | Use |
| --- | --- |
| list_projects, get_active_project | Paginate with offset and limit, or get the active summary |
| open_project, get_project_details, get_timeline | Open by ID, inspect sources, read retained and removed source spans with edited offsets |
| analyze_silence, suggest_silence_cuts | Start a job. Optional start and end are edited times. Use minimum, threshold, before, after, pause, adaptive and mode |
| get_operation_status, cancel_operation | Pass projectId and operationId. Poll until completed, failed or cancelled. Only the latest operation is available |
| trim_video, remove_ranges | Propose keeping start through end, or removing ranges of objects with start and end |
| preview_edits, apply_edits | Supply projectId and proposalId. Pass restore true to exit preview. Optional exclude adds zero-based cut indices before application. Restore before changing exclusions |
| undo_edit, redo_edit, save_project | Use the current editor's history and storage path |

For example, ask the client to call suggest_silence_cuts with `{"projectId":"YOUR_ID","mode":"balanced","minimum":2000}`. Poll get_operation_status with the returned operationId. Read result.proposal, ask for preview and review in RECedit. If no protected interval is removable, a proposal may be absent. No analysis operation commits an edit.

## Audio and edit decisions

AVAssetReader decodes only selected retained source spans into interleaved signed 16-bit PCM. A sample is an amplitude at a particular time. Each frame uses the strongest absolute channel amplitude divided by 32768, avoiding cancellation between opposite polarities. A 20 ms window at 48 kHz contains 960 frames. RMS is the square root of the mean of squared amplitudes. Computing 10 log10 of that mean gives the same dBFS value as 20 log10 of RMS. The lower bound is −120 dBFS, including digital zero.

The detector merges continuous quiet windows. Each retained interval ends a run. The detector uses sample presentation times and the microphone track's available time range, so an absent track offset cannot create artificial silence. Every 250 windows a fixed histogram estimates a low percentile. Clearly separated levels allow a more conservative cutoff. A noise estimate never raises the configured threshold. RMS cannot identify words, intentional silence or quiet speech.

| Mode | Threshold | Minimum | Pause floor |
| --- | --- | --- | --- |
| Conservative | −46 dBFS | 2200 ms | 650 ms |
| Balanced | −40 dBFS | 1500 ms | 300 ms |
| Aggressive | −36 dBFS | 800 ms | 300 ms |

The defaults protect 250 ms after preceding speech and 200 ms before following speech. This leaves at least 450 ms even with a 300 ms pause floor. The detector also pads the ends of the recording. A larger floor splits the extra time across both boundaries. Review before applying.

Swift uses a utility-priority detached Task, cooperative cancellation, a lock for progress and one cached result keyed by media path, file identity, length, modification date, track, selected ranges and settings. The operation ID is excluded. PCM buffers are released incrementally. The editor keeps section metadata. AVPlayer ownership remains on the main actor.

A proposal snapshots the committed source intervals and editor revision. The Dart service merges overlapping edited cuts, maps back through Timeline.slice and keeps any excluded material. For retained intervals [0,1000) and [4000,7000), source time 4450 maps to edited time 1450. The preview swaps AVMutableComposition instances without modifying MovieProject.edit. Apply replaces retained intervals for all tracks in one EditHistory change. Changing the timeline invalidates the proposal. Export is unavailable during preview.

## Reading order and troubleshooting

1. Start with lib/features/silence/domain/proposal.dart for range merging and settings. Then read lib/features/editor/presentation/controllers/analysis.dart and editor_controller.dart for cancellation and revision guards.
2. Follow pigeons/recorder.dart into macos/Runner/Media/Editing/ProjectBridge.swift and AudioAnalysisService.swift. EditorSession.swift demonstrates optional storage of the original composition and restoration.
3. Inspect lib/features/silence/presentation/widgets/panel.dart, editor/presentation/screens/editor_screen.dart and editor/presentation/widgets/timeline_view.dart for local controls and highlights. library/presentation/screens/library_screen.dart opens the same editor for either entry point.
4. Read lib/features/mcp/domain/tools.dart, application/mcp_notifier.dart and integration.dart, data/server.dart and presentation/widgets/settings.dart for schemas, permissions and editor dispatch, HTTP adaptation and preferences. tool/recedit_stdio.dart is a standalone Dart client transport.
5. Compare test/mcp_test.dart, test/silence_editor_test.dart and macos/RunnerTests/RunnerTests.swift with the workflow above.

For 401, recopy the token after rotation. For 403, check the exact Host and Origin. For 404 after restart, initialize again. For 405 on GET, use Streamable HTTP POST. For a busy editor, finish the dialog, export or analysis. For stale proposals, request a new analysis. If silence is missed, inspect audio availability and shorten the minimum or raise the threshold carefully. If words are clipped, lower the threshold or enlarge the padding. Test exports in an external player.
