import '../editor/edit_model.dart';
import 'catalog.dart';

typedef Invoke = Future<Json> Function(String client, String name, Json args);
final descriptions = {
  for (final n in extraTools) n: describe(n),
  'list_projects':
      'List authorized non-trash projects. Use offset and limit to page.',
  'get_active_project': 'Read the currently open recording, or null.',
  'open_project': 'Open a permitted recording from the library. Close other projects first.',
  'get_project_details': 'Read active project dimensions, tracks, audio, timing and edit revision. Tracks are listed top to bottom: index 0 is the front of the picture, and video tracks come before audio tracks.',
  'get_timeline': 'Read retained and removed source intervals with edited offsets, and the timeline tracks. Tracks are listed top to bottom: index 0 is the front of the picture, and video tracks come before audio tracks. Times are milliseconds, end exclusive.',
  'analyze_silence': 'Start local microphone analysis on an edited interval. Poll get_operation_status for source and edited results.',
  'suggest_silence_cuts': 'Start analysis and propose protected pause cuts. Poll get_operation_status. No edits are committed.',
  'trim_video': 'Propose keeping only [start,end) in edited milliseconds.',
  'remove_ranges':
      'Propose removing one or more [start,end) ranges in edited milliseconds.',
  'preview_edits': 'Display a proposal in the editor without saving. Set restore to return to the current timeline.',
  'apply_edits': 'Apply accepted cuts in one undo step, subject to local approval. Optional exclude lists zero-based cut indices.',
  'undo_edit': 'Undo one edit in the open project, subject to local approval.',
  'redo_edit': 'Redo one edit in the open project, subject to local approval.',
  'save_project': 'Flush existing non-destructive edits to project metadata.',
  'get_operation_status': 'Read progress, completion, detected sections and proposal for the latest operation.',
  'cancel_operation': 'Cancel the specified active microphone analysis.',
  'get_project_script': 'Read the project script text, word count, version and edit revision.',
  'set_project_script': 'Preview or update the project script text. Preview only by default. Set previewOnly false to apply with permission.',
  'analyze_speech': 'Start local on-device speech transcription on an edited interval. Poll get_operation_status for progress and results.',
  'get_transcript': 'Read cached transcript segments mapped to both source and edited millisecond timestamps. Requires speech analysis permission.',
  'get_narration_segments': 'Build structured narration beats with pause durations, energy peaks, optional script alignment and webcam sample hints.',
  'begin_visual_upload': 'Begin a chunked visual clip upload into the authorized project. Returns uploadId and maxChunkBytes (65536). Never accepts host file paths.',
  'append_visual_chunk': 'Append a base64-encoded chunk (up to 64 KB decoded) to an active visual upload owned by this project.',
  'commit_visual_upload': 'Finalize and validate an uploaded visual clip, staging it for placement on the project visual track.',
  'abort_visual_upload': 'Abort an active visual upload owned by this project and remove any temporary staged data.',
  'import_visual_clip': 'Convenience single-call import for small visual clips (up to 48 KB raw). Stages the validated clip for placement.',
  'list_visual_clips': 'List visual clips currently placed on the project timeline and staged clips ready to be placed. Exposes only relativeMediaPath.',
  'place_visual_clip': 'Preview or place a staged visual clip at a source millisecond range on the visual track. Preview only by default.',
  'update_visual_clip': 'Preview or update placement, trim, fit mode, audio or metadata for an existing visual clip. Preview only by default.',
  'remove_visual_clip': 'Preview or remove a visual clip from the timeline non-destructively (media file is preserved). Preview only by default.',
  'propose_visual_plan': 'Atomically validate and preview or apply a batch of 1-50 visual clip placements in one undo step. Preview only by default.',
  'get_sync_preview': 'Sample bounded composite frames (max 12) around visual clip boundaries mapped to edited milliseconds for sync verification.',
  'list_project_assets': 'List all assets in the Schema v2 project asset pool with usage counts. Exposes only sanitized relativeMediaPath inside Media/ (or null for ai_placeholder).',
  'get_clip_details': 'Read details for a single timeline clip including its backing asset, optional clip group, and immediate same-track neighbors.',
  'list_timeline_clips': 'List timeline clips across all tracks (or filtered to one trackId) ordered by timelineStartMs, with the tracks and total timelineDurationMs. Tracks are listed top to bottom: index 0 is the front of the picture, and video tracks come before audio tracks.',
  'list_tracks': 'List timeline tracks with settings, frame and clip count. Tracks are listed top to bottom: index 0 is the front of the picture, and video tracks come before audio tracks. Track order is the only stacking order.',
  'add_track': 'Preview or add an empty video or audio track. Preview only by default; single undo step when applied.',
  'update_track': 'Preview or change a track name, color, height, locked, hidden, muted, solo or syncLock. Clips on a locked track cannot be edited until it is unlocked here or in the editor. Preview only by default; single undo step when applied.',
  'reorder_track': 'Preview or move a track to an index of the final top-to-bottom list. Index 0 is the front of the picture. Video tracks stay above audio tracks, so the index is limited to tracks of the same kind. Preview only by default; single undo step when applied.',
  'delete_track': 'Preview or delete a track and the clips on it. Requires deleteClips true when the track has clips, and reports how many are removed. Media stays in the asset pool. Locked tracks are refused. Preview only by default; single undo step when applied.',
  'list_layout_presets': 'List layout presets with canvas size and slots, top to bottom. Each slot becomes a track; the first is the front of the picture.',
  'get_layout_preset': 'Read a layout preset: its canvas and its slots, top to bottom, with frames in canvas pixels.',
  'save_current_layout_as_preset': 'Save the current canvas, tracks, order and frames as a new layout preset. No media is stored.',
  'update_layout_preset': 'Replace a custom layout preset with the current canvas, tracks, order and frames. No media is stored.',
  'apply_layout_preset': 'Preview or apply a layout preset as a template. Slots are matched to tracks by role and missing tracks are created. Clips are never deleted, moved, trimmed or restacked, and locked tracks keep their frames. A timeline with clips keeps its canvas size and frames set by hand unless changeCanvas or resetFrames is true. trackChanges lists the tracks added and changed. Preview only by default; one undo step when applied.',
  'list_clip_groups': 'List all clip groups in the Schema v2 project with member clip IDs, name and optional color.',
  'validate_timeline': 'Validate the active Schema v1/v2 timeline and report gaps, missing assets, unresolved placeholders, overlaps, audio gaps, off-canvas or invisible layers, invalid source ranges, broken groups and aspect ratio mismatches with suggested fixes.',
  'create_ai_placeholder': 'Preview or create an ai_placeholder asset in the project asset pool (no media file on disk). Preview only by default.',
  'batch_create_placeholders': 'Atomically validate and preview or create 1-50 ai_placeholder assets in the project asset pool. Preview only by default.',
  'commit_asset_upload': 'Finalize an active chunked upload into Media/Assets/ as a Schema v2 ProjectAsset, optionally replacing an existing clip asset atomically.',
  'add_clip_to_timeline': 'Preview or add a clip referencing an existing project asset onto the timeline. Pass trackId to choose a track; otherwise a suitable unlocked track is used, or created. Preview only by default; single undo step when applied.',
  'move_clip': 'Preview or move a timeline clip (or its linked group) to a new timelineStartMs and optional trackId of the same kind. Preview only by default; single undo step when applied.',
  'update_clip': 'Preview or update clip label, trim, timeline timing, fit mode, audio or layerOverride. Preview only by default; single undo step when applied.',
  'split_clip': 'Preview or split a clip (and optionally its linked group) at timestampMs. Preview only by default; single undo step when applied.',
  'remove_clip': 'Preview or remove a clip (and optionally its linked group) from the timeline non-destructively (asset is preserved). Preview only by default.',
  'replace_clip_asset': 'Preview or swap a clip to reference another asset in the pool while preserving timeline bounds safely. Preview only by default.',
  'group_clips': 'Preview or group 2+ clips into a linked clip group. Preview only by default; single undo step when applied.',
  'ungroup_clips': 'Preview or dissolve a clip group while keeping all member clips on the timeline. Preview only by default; single undo step when applied.',
  'update_group': 'Preview or rename / recolor an existing clip group. Preview only by default; single undo step when applied.',
  'list_asset_folders': 'List all asset folders in the project with direct itemCount, subfolderCount and rootAssetCount.',
  'create_asset_folder': 'Preview or create a new asset folder in the project asset library. Preview only by default.',
  'update_asset_folder': 'Preview or rename/move an asset folder. Set moveToRoot true to move to the root level. Rejects circular parent chains. Preview only by default.',
  'delete_asset_folder': 'Preview or delete an asset folder with configurable onNonEmpty handling (move_to_root, move_to_parent, move_to_folder, reject_if_non_empty, delete_unreferenced). Preview only by default.',
  'update_asset': 'Preview or update asset label, folder assignment (folderId or moveToRoot), prompt, scriptBeatRef or transcriptRef. Preview only by default.',
  'delete_asset': 'Preview or permanently delete an unreferenced asset from the project asset pool. Rejects if still referenced by timeline clips. Preview only by default.',
  'update_project_metadata': 'Preview or update project title/name, YouTube description and normalized tags (supports full tags list, addTags, removeTags). Preview only by default.',
  'begin_thumbnail_upload': 'Begin a chunked custom project thumbnail upload (image/png, image/jpeg or image/webp, up to 10 MB). Returns uploadId and maxChunkBytes (65536). Never accepts host file paths.',
  'append_thumbnail_chunk': 'Append a base64-encoded chunk (up to 64 KB decoded) to an active thumbnail upload owned by this project.',
  'commit_thumbnail_upload': 'Finalize and validate an uploaded custom project thumbnail. Updates project metadata without exposing raw host file paths.',
  'abort_thumbnail_upload': 'Abort an active thumbnail upload owned by this project and remove any temporary staged data.',
  'set_project_thumbnail': 'Convenience single-call upload for small custom project thumbnails (up to 48 KB raw). Never accepts host file paths.',
  'clear_project_thumbnail': 'Preview or clear the custom thumbnail for the project. Preview only by default.',
};

String describe(String n) {
  final about = n.replaceAll('_', ' ');
  if (images.contains(n) || graphs.contains(n)) {
    return '$about. Returns encoded MCP image content and timestamp metadata. Edited milliseconds unless original is selected. Requires image permissions.';
  }
  if (visual.contains(n)) {
    return '$about. Returns sampled luma differences, in milliseconds. Requires visual analysis access.';
  }
  if (commands.containsKey(n) || n == 'execute_edit_plan') {
    return '$about. Uses edited milliseconds unless specified. Preview only by default. Set previewOnly false for one undoable edit with permission. Returns revision, proposal and change summary.';
  }
  return '$about. Returns structured project or operation information. All timestamps use milliseconds. Requires relevant access to the active project.';
}

Json integer(int min, int max, String text) => {
  'type': 'integer',
  'minimum': min,
  'maximum': max,
  'description': text,
};
final ms = integer(0, 864000000, 'Edited milliseconds, exclusive end');
final identifier = {'type': 'string', 'minLength': 1, 'maxLength': 128};
Json object(Json fields, List<String> required) => {
  'type': 'object',
  'properties': fields,
  'required': required,
  'additionalProperties': false,
};
Json schema(String name) {
  if (extraTools.contains(name)) return extendedSchema(name);
  final fields = <String, dynamic>{'projectId': identifier};
  final required = ['projectId'];
  switch (name) {
    case 'list_projects':
      return object({
        'offset': integer(0, 1000000, 'Page offset'),
        'limit': integer(1, 100, 'Page size'),
      }, []);
    case 'get_active_project':
      return object({}, []);
    case 'analyze_silence':
    case 'suggest_silence_cuts':
      fields.addAll({
        'start': ms,
        'end': ms,
        'mode': {
          'type': 'string',
          'enum': ['balanced', 'conservative', 'aggressive'],
        },
        'threshold': {
          'type': 'number',
          'minimum': -90,
          'maximum': -10,
          'description': 'Silence threshold in dBFS',
        },
        'minimum': integer(100, 60000, 'Minimum quiet duration in ms'),
        'before': integer(0, 5000, 'Protect before speech in ms'),
        'after': integer(0, 5000, 'Protect after speech in ms'),
        'pause': integer(0, 10000, 'Minimum retained pause in ms'),
        'adaptive': {'type': 'boolean'},
      });
    case 'trim_video':
      fields.addAll({'start': ms, 'end': ms});
      required.addAll(['start', 'end']);
    case 'remove_ranges':
      fields['ranges'] = {
        'type': 'array',
        'minItems': 1,
        'maxItems': 500,
        'items': object({'start': ms, 'end': ms}, ['start', 'end']),
      };
      required.add('ranges');
    case 'preview_edits':
    case 'apply_edits':
      fields['proposalId'] = identifier;
      required.add('proposalId');
      if (name == 'preview_edits') {
        fields['restore'] = {'type': 'boolean'};
      } else {
        fields['exclude'] = {
          'type': 'array',
          'items': integer(0, 1000000, 'Cut index'),
          'maxItems': 500,
        };
      }
    case 'get_operation_status':
    case 'cancel_operation':
      fields['operationId'] = identifier;
      required.add('operationId');
  }
  return object(fields, required);
}

/// Explains arguments that existed in an earlier release and were removed.
void rejectRemovedArguments(String name, Json args) {
  if (args.containsKey('zIndex') && projectV2Edits.contains(name)) {
    throw const FormatException(
      'zIndex is no longer supported. Track order decides stacking: use '
      'reorder_track (index 0 is the front) or move the clip to another track.',
    );
  }
}

void validate(dynamic value, Json rule, [String field = 'arguments']) {
  Never invalid() => throw FormatException('Invalid $field');
  if (rule['oneOf'] != null) {
    if (value is! Map || !commands.containsKey(value['action'])) invalid();
    final args = Map<String, dynamic>.from(value)..remove('action');
    validate(args, commands[value['action']]!);
    return;
  }
  switch (rule['type']) {
    case 'object':
      if (value is! Map) invalid();
      final props = rule['properties'] as Json;
      for (final key in rule['required']) {
        if (!value.containsKey(key)) throw FormatException('Missing $key');
      }
      for (final key in value.keys) {
        if (!props.containsKey(key)) invalid();
        validate(value[key], props[key], key);
      }
    case 'array':
      if (value is! List ||
          value.length < (rule['minItems'] ?? 0) ||
          value.length > rule['maxItems']) {
        invalid();
      }
      for (final item in value) {
        validate(item, rule['items'], field);
      }
    case 'string':
      final minLength = rule['minLength'] as int? ?? 1;
      final maxLength = rule['maxLength'] as int? ?? 128;
      if (value is! String ||
          value.length < minLength ||
          value.length > maxLength ||
          rule['enum'] != null && !rule['enum'].contains(value)) {
        invalid();
      }
    case 'boolean':
      if (value is! bool) invalid();
    default:
      if (value is! num ||
          !value.isFinite ||
          rule['type'] == 'integer' && value is! int ||
          value < rule['minimum'] ||
          value > rule['maximum']) {
        invalid();
      }
  }
}

// Optional fields allow responses to vary by source, operation state and mode.
Json responseSchema(String n) {
  const list = {'type': 'array'},
      obj = {'type': 'object'},
      intType = {'type': 'integer'},
      str = {'type': 'string'};
  return {
    'type': 'object',
    'additionalProperties': true,
    'description': descriptions[n],
    'properties': {
      'revision': intType,
      'projectId': str,
      if (capture.contains(n)) ...{
        'devices': n.startsWith('get_available_') ? list : obj,
        'status': str,
        'durationMs': intType,
      },
      if (n == 'get_application_status' ||
          n == 'get_available_capabilities') ...{
        'tools': list,
        'permissions': obj,
        'unsupported': list,
      },
      if (presetWrites.contains(n) || n == 'list_layout_presets') 'names': list,
      if (n == 'list_layout_presets') 'presets': list,
      if (n == 'get_layout_preset') ...{'layout': obj, 'slots': list},
      if (projectActions.contains(n)) ...{'closed': flag, 'favorite': flag},
      if (n == 'inspect_silence') ...{
        'section': obj,
        'activity': obj,
        'frames': list,
      },
      if (narration.contains(n)) ...{
        'script': obj,
        'hasScript': flag,
        'wordCount': intType,
        'previousText': str,
        'proposedText': str,
        'preview': flag,
        'operationId': str,
        'available': flag,
        'locale': str,
        'reason': str,
        'segments': list,
        'beats': list,
      },
      if (visuals.contains(n)) ...{
        'uploadId': str,
        'clipId': str,
        'clip': obj,
        'clips': list,
        'staged': list,
        'count': intType,
        'stagedCount': intType,
        'expectedBytes': intType,
        'maxChunkBytes': intType,
        'offset': intType,
        'chunkBytes': intType,
        'bytesWritten': intType,
        'bytes': intType,
        'aborted': flag,
        'proposalId': str,
        'preview': flag,
        'previousClips': list,
        'proposedClips': list,
        'frames': list,
        'paddingMs': intType,
      },
      if (projectV2.contains(n)) ...{
        'assets': list,
        'asset': obj,
        'clip': obj,
        'rightClip': obj,
        'replacedClip': obj,
        'clips': list,
        'groups': list,
        'group': {
          'type': ['object', 'null'],
        },
        'neighbors': obj,
        'count': intType,
        'timelineDurationMs': intType,
        'proposalId': str,
        'preview': flag,
        'previousClips': list,
        'proposedClips': list,
        'previousGroups': list,
        'proposedGroups': list,
        'tracks': list,
        'track': obj,
        'trackId': str,
        'createdTrackId': str,
        'previousTracks': list,
        'proposedTracks': list,
        'removedClipCount': intType,
        'removedClipIds': list,
        'assetPreserved': flag,
        'groupId': str,
        'splitGroupId': str,
        'folders': list,
        'folder': obj,
        'folderId': str,
        'rootAssetCount': intType,
        'deletedFolderIds': list,
        'deletedAssetIds': list,
        'deleted': flag,
      },
      if (projectMetadataTools.contains(n)) ...{
        'title': str,
        'name': str,
        'description': str,
        'tags': list,
        'preview': flag,
        'previous': obj,
        'proposed': obj,
      },
      if (thumbnailTools.contains(n)) ...{
        'uploadId': str,
        'mimeType': str,
        'expectedBytes': intType,
        'maxChunkBytes': intType,
        'offset': intType,
        'chunkBytes': intType,
        'bytesWritten': intType,
        'bytes': intType,
        'aborted': flag,
        'hasCustomThumbnail': flag,
        'preview': flag,
      },
      if (exports.contains(n)) ...{
        'widthPx': intType,
        'heightPx': intType,
        'durationMs': intType,
        'estimatedBytes': intType,
        'presets': obj,
        'codecs': list,
        'cancelRequested': flag,
      },
      if ([
        'open_project',
        'get_project_details',
        'undo_edit',
        'redo_edit',
        'save_project',
        'apply_edits',
        'preview_edits',
      ].contains(n)) ...{
        'name': str,
        'duration': intType,
        'editedDuration': intType,
        'sources': list,
        'tracks': list,
        'preview': flag,
      },
      if (n.contains('silence') ||
          n.contains('operation') ||
          n == 'exclude_silence_segment') ...{
        'operationId': str,
        'proposalId': str,
        'sections': list,
        'removedMs': intType,
      },

      if (images.contains(n)) ...{
        'frames': list,
        'timestamps': list,
        'columns': intType,
      },
      if (graphs.contains(n)) ...{
        'width': intType,
        'height': intType,
        'startMs': intType,
        'endMs': intType,
        'pixelsPerMs': {'type': 'number'},
      },
      if (visual.contains(n)) ...{
        'samples': list,
        'metric': str,
        'intervalMs': intType,
      },
      if (playback.contains(n)) ...{
        'positionMs': intType,
        'durationMs': intType,
        'playing': flag,
        'workspace': str,
      },
      if (commands.containsKey(n) ||
          [
            'execute_edit_plan',
            'apply_edit_plan',
            'restore_project_snapshot',
            'set_background_image',
            'split_at_playhead',
            'ripple_delete',
          ].contains(n)) ...{
        'proposalId': str,
        'proposed': obj,
        'previous': obj,
        'trackChanges': obj,
        'commands': list,
        'beforeMs': intType,
        'afterMs': intType,
      },
      if (readouts.contains(n) || n == 'get_timeline') ...{
        'layout': obj,
        'tracks': list,
        'mapping': list,
        'removed': list,
        'retained': list,
        'markers': list,
        'playheadMs': intType,
        'peaks': list,
        'snapshots': list,
      },
      if ([
        'list_projects',
        'get_recent_projects',
        'search_projects',
      ].contains(n))
        'projects': list,
      if (n == 'get_active_project')
        'project': {
          'type': ['object', 'null'],
        },
      if (snapshots.contains(n)) ...{
        'snapshot': obj,
        'other': obj,
        'edit': obj,
      },
      if (exports.contains(n) ||
          n.contains('operation') ||
          n.contains('analysis'))
        'state': str,
    },
  };
}
