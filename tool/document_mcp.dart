import 'dart:convert';
import 'dart:io';

import 'package:recedit/features/mcp/domain/catalog.dart';
import 'package:recedit/features/mcp/domain/media_catalog.dart';
import 'package:recedit/features/mcp/domain/tools.dart';

dynamic example(String key, Map rule) {
  if (rule['type'] is List) return null;
  if (rule['enum'] != null) return rule['enum'].first;
  if (key == 'commands') {
    return [
      {'action': 'trim_start', 'durationMs': 500},
    ];
  }
  if (key == 'changes') {
    return {
      'webcam': {'alignment': 'bottomRight', 'margin': 32},
    };
  }
  if (key == 'timestamps') return [0, 1000];
  if (key == 'color') return '#101828';
  if (key == 'volume') return .85;
  if (key == 'height') return 720;
  if (key == 'width') return 320;
  if (key == 'index' || key == 'start') return 0;
  if (key == 'dataBase64') return 'AAAA';
  if (key == 'offset') return 0;
  if (key == 'clipIds') return ['example-clip-1', 'example-clip-2'];
  if (key == 'tags' || key == 'addTags' || key == 'removeTags') {
    return ['tutorial', 'flutter'];
  }
  if (key == 'layerOverride') {
    return {'x': 24, 'y': 24, 'width': 640, 'height': 360};
  }
  return switch (rule['type']) {
    'object' => {
      for (final k in rule['required']) k: example(k, rule['properties'][k]),
    },
    'array' => [example('', rule['items'])],
    'boolean' => true,
    'integer' => 1000,
    'number' => 1,
    _ => key == 'name' ? 'Tutorial' : 'example-$key',
  };
}

String access(String n) {
  if (n == 'call_tool') return 'Those of the tool it runs';
  if (mediaToolNames.contains(n)) {
    return n.startsWith('list_')
        ? 'Manage project assets, clips & groups'
        : 'Manage project assets, clips & groups. Placing on the timeline also needs Create proposals.';
  }
  if (capture.contains(n)) {
    return 'Recording devices. Starting asks in RECedit, unless edits apply automatically.';
  }
  if (graphs.contains(n)) {
    return 'Timeline images, audio for waveform, image and original access for thumbnails, webcam if present.';
  }
  if (n == 'inspect_silence') {
    return 'Audio, images, original frames and visual activity.';
  }
  if (images.contains(n) || visual.contains(n)) {
    return [
      if (n == 'get_project_thumbnail') 'Thumbnails',
      visual.contains(n) ? 'Visual activity' : 'Extract images',
      'original access for raw tracks, original time or before/after',
      'webcam for composites or camera when present',
    ].join(', ');
  }
  if (playback.contains(n)) return 'Playback and workspace';
  if (presetWrites.contains(n)) return 'Manage presets';
  if (exports.contains(n)) {
    return ['get_export_progress', 'get_export_result'].contains(n)
        ? 'Read'
        : 'Export';
  }
  if (projectActions.contains(n) ||
      ['save_project', 'create_project_snapshot'].contains(n)) {
    return 'Manage and save projects';
  }
  if ([
    'list_projects',
    'get_recent_projects',
    'search_projects',
    'open_project',
  ].contains(n)) {
    return 'Library access for library-wide scope';
  }
  if (n == 'get_project_script' ||
      n == 'list_visual_clips' ||
      projectV2Reads.contains(n)) {
    return 'Read';
  }
  if (projectV2Assets.contains(n)) {
    return 'Manage project assets, clips & groups';
  }
  if (projectV2Edits.contains(n)) {
    return 'Create proposals (preview) or Manage project assets, clips & groups (apply)';
  }
  if (projectMetadataTools.contains(n)) {
    return 'Create proposals (preview) or Manage and save projects (apply)';
  }
  if (n == 'clear_project_thumbnail') {
    return 'Create proposals (preview) or Manage and save projects / Manage project assets, clips & groups (apply)';
  }
  if (thumbnailTools.contains(n)) {
    return 'Manage and save projects or Manage project assets, clips & groups';
  }
  if (n == 'set_project_script') {
    return 'Create proposals (preview) or Edit project script (apply)';
  }
  if ([
    'begin_visual_upload',
    'append_visual_chunk',
    'abort_visual_upload',
  ].contains(n)) {
    return 'Import & sync generated visual clips or Manage project assets, clips & groups';
  }
  if (['commit_visual_upload', 'import_visual_clip'].contains(n)) {
    return 'Import & sync generated visual clips';
  }
  if ([
    'place_visual_clip',
    'update_visual_clip',
    'remove_visual_clip',
    'propose_visual_plan',
  ].contains(n)) {
    return 'Create proposals (preview) or Import & sync generated visual clips (apply)';
  }
  if (n == 'get_sync_preview') {
    return 'Extract images, webcam content if present';
  }
  if (['analyze_speech', 'get_transcript', 'get_narration_segments'].contains(n)) {
    return 'Analyze speech and transcripts';
  }
  if (['get_operation_status', 'cancel_operation'].contains(n)) {
    return 'Analyze audio (silence) or Analyze speech and transcripts (speech)';
  }
  if ([
        'analyze_silence',
        'get_silence_segments',
        'get_audio_analysis_status',
      ].contains(n) ||
      n.startsWith('get_audio')) {
    return 'Analyze audio';
  }
  if (n == 'suggest_silence_cuts') return 'Analyze audio and create proposals';
  if (['trim_video', 'remove_ranges', 'exclude_silence_segment'].contains(n)) {
    return 'Create proposals';
  }
  if (n == 'preview_edits') return 'Preview proposals';
  if (['undo_edit', 'redo_edit', 'apply_edits'].contains(n)) {
    return 'Apply timeline changes';
  }
  if (n == 'apply_edit_plan') return 'All saved command permissions';
  if (n == 'execute_edit_plan' || n == 'restore_project_snapshot') {
    return 'Create proposals and all affected categories (layout, timeline, audio). Silence removal also needs audio analysis, original frames and visual activity.';
  }
  if (commands.containsKey(n) ||
      [
        'set_background_image',
        'split_at_playhead',
        'ripple_delete',
      ].contains(n)) {
    return 'Create proposals and ${n.contains("audio")
        ? "modify audio"
        : RegExp("layout|webcam|background").hasMatch(n)
        ? "edit layout"
        : "apply timeline changes"}';
  }
  return 'Read';
}

void main() {
  final out = StringBuffer('''# RECedit MCP reference

Generated by `fvm dart run tool/document_mcp.dart` from the runtime registry. ${descriptions.length} tools, of which tools/list shows ${coreTools.length} by default (marked Core). find_tools searches the others and call_tool runs them; calling them by name also works.

Every call requires the local bearer token and Read project information. Project calls also require authorized scope. The permissions below are additive. Ask mode requires approval in RECedit. For inline edit previews add Extract images and Webcam content where present. Replace example identifiers with values returned by the server and use timestamps inside your recording.

Schemas describe arguments and structuredContent. Optional properties vary by mode and operation state. Additional properties are allowed in responses. Image bytes arrive separately as MCP image content blocks in result order. Errors use isError. Times use milliseconds with exclusive ends. See [workflow examples](MCP_EXAMPLES.md).
''');
  for (final name in descriptions.keys.toList()..sort()) {
    final input = schema(name);
    final args = name == 'call_tool'
        ? {
            'name': 'group_clips',
            'arguments': {
              'projectId': 'example-projectId',
              'clipIds': ['example-clip-1', 'example-clip-2'],
            },
          }
        : example('', input);
    validate(args, input);
    out.writeln('''
## $name${coreTools.contains(name) ? ' (Core)' : ''}

${descriptions[name]}

Permissions — ${access(name)}

Input schema

```json
${jsonEncode(input)}
```

Response schema

```json
${jsonEncode(responseSchema(name))}
```

Example tools/call parameters

```json
${jsonEncode({'name': name, 'arguments': args})}
```''');
  }
  File('MCP_TOOLS.md').writeAsStringSync(out.toString());
}
