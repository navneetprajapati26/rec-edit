import '../../editor/domain/edit_model.dart';
import 'catalog.dart';
import 'media_catalog.dart';

typedef Invoke = Future<Json> Function(String client, String name, Json args);
final descriptions = {
  for (final n in extraTools) n: describe(n),
  ...mediaToolDescriptions,
  'get_application_status': 'Check what RECedit is doing and which permissions are on. Call this first; it also returns the open project.',
  'find_tools': 'Search all RECedit tools by what you want to do, and get up to 10 matches with their arguments. Use it when no listed tool fits, then run the match with call_tool.',
  'call_tool': 'Run any RECedit tool by name, with the arguments find_tools describes. It has the same checks and permissions as calling that tool directly.',
  'update_layout': 'Move, resize or style the screen, the webcam and the canvas background for the whole video. To change a single clip use update_clip. Preview only by default: set previewOnly false to apply in one undo step.',
  'execute_edit_plan': 'Run 1-32 timeline, layout and sound commands as one undo step: trim_video, remove_ranges, keep_only_ranges, remove_silence, markers, volume and more. Each command uses the timeline left by the one before it. Preview only by default: set previewOnly false to apply, or pass the proposalId to apply_edit_plan.',
  'apply_edit_plan': 'Apply a proposalId that a preview returned from execute_edit_plan or from any tool with previewOnly. A proposal expires when the project changes.',
  'get_video_frame': 'See the video at one edited time as an image, to check a layout or an edit. source chooses the finished picture (composite), the screen or the webcam.',
  'get_video_contact_sheet': 'See up to 24 frames of a time range in one image. Use it to get an overview before looking at single frames.',
  'create_project_snapshot': 'Save the current edit under a name, to return to it later. Do this before large changes.',
  'restore_project_snapshot': 'Go back to a saved snapshot by its snapshotId. Preview only by default: set previewOnly false to apply in one undo step.',
  'set_export_configuration': 'Choose the export size, frame rate, quality, loudness (targetLufs), file name and destination, and read the estimated file size.',
  'export_video': 'Start exporting the timeline to an MP4 file with the current export configuration. Poll get_export_progress; the user chooses the file unless destination is folder.',
  'get_export_progress': 'Read whether the export is running, finished or failed, with its progress from 0 to 1.',
  'list_projects': 'List the projects you may open, with id, name and duration. Use offset and limit to page.',
  'get_active_project': 'Read the open project: its id, size, duration, tracks, counts and revision, or null when none is open. Use it to get projectId and to see whether changes are saved.',
  'open_project': 'Open a project from list_projects in the editor. Editing tools only work on the open project, so close any other one first.',
  'get_project_details': 'Read active project dimensions, tracks, audio, timing and edit revision. Tracks are listed top to bottom: index 0 is the front of the picture, and video tracks come before audio tracks.',
  'get_timeline': 'Read which parts of the timeline hold media: retained and removed source ranges, gaps, and the tracks with their settings. Tracks are listed top to bottom: index 0 is the front of the picture, and video tracks come before audio tracks. Times are milliseconds, end exclusive. For single clips use list_timeline_clips.',
  'analyze_silence': 'Start local microphone analysis on an edited interval. Poll get_operation_status for source and edited results.',
  'suggest_silence_cuts': 'Find pauses in the speech and propose cuts, without editing. Returns an operationId: poll get_operation_status, then pass the proposalId to apply_edits.',
  'trim_video': 'Propose keeping only [start,end) in edited milliseconds.',
  'remove_ranges':
      'Propose removing one or more [start,end) ranges in edited milliseconds.',
  'preview_edits': 'Display a proposal in the editor without saving. Set restore to return to the current timeline.',
  'apply_edits': 'Apply the cuts proposed by suggest_silence_cuts, trim_video or remove_ranges in one undo step. exclude lists the zero-based cuts to keep.',
  'undo_edit': 'Undo the last edit in the open project.',
  'redo_edit': 'Redo one edit in the open project, subject to local approval.',
  'save_project': 'Write the edits made so far to disk. Call it when you finish; originals are never changed.',
  'get_operation_status': 'Read the progress and result of an analysis or export by its operationId, also when it is queued or finished.',
  'cancel_operation':
      'Cancel a queued or running analysis or export by its operationId.',
  'get_project_script':
      'Read the project script text, word count, version and edit revision.',
  'set_project_script': 'Preview or update the project script text. Preview only by default. Set previewOnly false to apply with permission.',
  'analyze_speech': 'Transcribe the narration on this device. Returns an operationId: poll get_operation_status, then read get_transcript.',
  'get_transcript': 'Read what is said and when, in source and edited milliseconds, after analyze_speech has finished.',
  'get_narration_segments': 'Build structured narration beats with pause durations, energy peaks, optional script alignment and webcam sample hints.',
  'begin_visual_upload': 'Start sending a video or audio file that exists only on your side; returns uploadId and maxChunkBytes (65536). Send it with append_visual_chunk and finish with commit_asset_upload. For files on this Mac use import_files.',
  'append_visual_chunk': 'Send the next base64 piece (up to 64 KB decoded) of an upload started with begin_visual_upload. offset is the number of bytes sent so far.',
  'commit_visual_upload': 'Finalize and validate an uploaded visual clip, staging it for placement on the project visual track.',
  'abort_visual_upload': 'Abort an active visual upload owned by this project and remove any temporary staged data.',
  'import_visual_clip': 'Convenience single-call import for small visual clips (up to 48 KB raw). Stages the validated clip for placement.',
  'list_visual_clips': 'List visual clips currently placed on the project timeline and staged clips ready to be placed. Exposes only relativeMediaPath.',
  'place_visual_clip': 'Preview or place a staged visual clip at a source millisecond range on the visual track. Preview only by default.',
  'update_visual_clip': 'Preview or update placement, trim, fit mode, audio or metadata for an existing visual clip. Preview only by default.',
  'remove_visual_clip': 'Preview or remove a visual clip from the timeline non-destructively (media file is preserved). Preview only by default.',
  'propose_visual_plan': 'Atomically validate and preview or apply a batch of 1-50 visual clip placements in one undo step. Preview only by default.',
  'get_sync_preview': 'Sample bounded composite frames (max 12) around visual clip boundaries mapped to edited milliseconds for sync verification.',
  'list_project_assets': 'List the media imported into this project (video, audio, images and placeholders) with ids and how often each is used. Use an asset id with add_clip_to_timeline.',
  'get_clip_details': 'Read details for a single timeline clip including its backing asset, optional clip group, and immediate same-track neighbors.',
  'list_timeline_clips': 'List the clips with ids, times, track, volume and frame, on all tracks or only trackId. Call it before moving, trimming or removing clips. Tracks are listed top to bottom: index 0 is the front of the picture, and video tracks come before audio tracks.',
  'list_tracks': 'List timeline tracks with settings, frame and clip count. Tracks are listed top to bottom: index 0 is the front of the picture, and video tracks come before audio tracks. Track order is the only stacking order.',
  'add_track': 'Add an empty video or audio track, for example for overlays or music. Preview only by default: set previewOnly false to apply in one undo step.',
  'update_track': 'Rename a track, or lock, hide, mute, solo, recolor or resize it. Clips on a locked track cannot be edited until it is unlocked. Preview only by default: set previewOnly false to apply in one undo step.',
  'reorder_track': 'Preview or move a track to an index of the final top-to-bottom list. Index 0 is the front of the picture. Video tracks stay above audio tracks, so the index is limited to tracks of the same kind. Preview only by default; single undo step when applied.',
  'delete_track': 'Preview or delete a track and the clips on it. Requires deleteClips true when the track has clips, and reports how many are removed. Media stays in the asset pool. Locked tracks are refused. Preview only by default; single undo step when applied.',
  'list_layout_presets': 'List layout presets with canvas size and slots, top to bottom. Each slot becomes a track; the first is the front of the picture.',
  'get_layout_preset': 'Read a layout preset: its canvas and its slots, top to bottom, with frames in canvas pixels.',
  'save_current_layout_as_preset': 'Save the current canvas, tracks, order and frames as a new layout preset. No media is stored.',
  'update_layout_preset': 'Replace a custom layout preset with the current canvas, tracks, order and frames. No media is stored.',
  'apply_layout_preset': 'Apply a saved layout by name, such as "YouTube Tutorial". Slots are matched to tracks by role and missing tracks are created; clips are never deleted, moved, trimmed or restacked, and locked tracks keep their frames. A timeline with clips keeps its canvas size and frames set by hand unless changeCanvas or resetFrames is true. trackChanges lists the tracks added and changed. Preview only by default: set previewOnly false to apply in one undo step.',
  'list_clip_groups': 'List all clip groups in the Schema v2 project with member clip IDs, name and optional color.',
  'validate_timeline': 'Check the timeline for problems before exporting: gaps, missing media, placeholders, overlaps, silent parts and layers outside the canvas, with suggested fixes.',
  'create_ai_placeholder': 'Preview or create an ai_placeholder asset in the project asset pool (no media file on disk). Preview only by default.',
  'batch_create_placeholders': 'Atomically validate and preview or create 1-50 ai_placeholder assets in the project asset pool. Preview only by default.',
  'commit_asset_upload': 'Finish an upload and add the file to the project assets. Pass replaceClipId to also swap it into an existing clip, such as a placeholder.',
  'add_clip_to_timeline': 'Put an asset from list_project_assets on the timeline as a new clip. Pass trackId to choose a track; otherwise a suitable unlocked track is used, or created; sound that would overlap other sound gets a free audio track. Preview only by default: set previewOnly false to apply in one undo step.',
  'move_clip': 'Move a clip, with its linked group, to another time or to another track of the same kind. Preview only by default: set previewOnly false to apply in one undo step.',
  'update_clip': 'Change one clip: trim it, set its volume, mute, label, fit mode or its own frame (layerOverride). Preview only by default: set previewOnly false to apply in one undo step.',
  'split_clip': 'Cut a clip, and optionally its linked group, in two at timestampMs. Preview only by default: set previewOnly false to apply in one undo step.',
  'remove_clip': 'Take a clip, and optionally its linked group, off the timeline and leave a gap; the asset stays in the project. To cut time out of every track use remove_ranges in execute_edit_plan. Preview only by default: set previewOnly false to apply in one undo step.',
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
  'update_publish_texts': 'Preview or write what each platform gets when the user publishes this project: YouTube title, description and tags; Instagram caption; LinkedIn title and post text. Write each one in the style of its platform. Only the platforms and fields you pass change; a field nobody wrote follows the project title, description and tags. Returns the texts of all platforms and any problems. It never publishes: the user checks the texts and uploads in the Publish tab. Mac app only. Preview only by default.',
  'set_thumbnail_from_asset': 'The simplest way to set the project thumbnail (cover), and the best for a PNG of any size up to 10 MB: one short call, no base64. First bring the image in with import_files, then pass its assetId here. The original file is used as it is, without compressing or resizing. Fails when the asset is not an image. Applies immediately. Check the result with get_project_thumbnail.',
  'begin_thumbnail_upload': 'Only for a client that runs a script; otherwise use import_files and set_thumbnail_from_asset. Begin a chunked custom project thumbnail upload (up to 10 MB). Always send image/png, at least 1280 x 720 and best 1920 x 1080 for 16:9. Never convert to WebP or JPEG or scale down to save bytes: that loses quality. Use image/jpeg or image/webp only when the original file already has that format. Returns uploadId and maxChunkBytes (65536). Never accepts host file paths.',
  'append_thumbnail_chunk': 'Append a base64-encoded chunk (up to 64 KB decoded) to an active thumbnail upload owned by this project.',
  'commit_thumbnail_upload': 'Finalize and validate an uploaded custom project thumbnail. Updates project metadata without exposing raw host file paths.',
  'abort_thumbnail_upload': 'Abort an active thumbnail upload owned by this project and remove any temporary staged data.',
  'set_project_thumbnail': 'Convenience single-call upload for a custom project thumbnail whose PNG is at most 48 KB raw. Always send image/png. When the PNG is larger, do not compress, convert or scale it: use import_files and set_thumbnail_from_asset. Never accepts host file paths.',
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

/// The names in tools/list, in a fixed order.
List<String> advertisedTools({required bool showAll}) =>
    (showAll ? descriptions.keys : coreTools).toList();

/// What a client needs to call [name].
Json toolSummary(String name) => {
  'name': name,
  'description': descriptions[name],
  'inputSchema': schema(name),
  'annotations': toolHints(name),
};

Json toolHints(String name) => {
  'readOnlyHint': isReadOnlyTool(name),
  'destructiveHint': isDestructiveTool(name),
  'idempotentHint': isIdempotentTool(name),
  'openWorldHint': false,
};

/// Tools whose name or description matches the words of [query], best first.
Json findTools(String query, int limit) {
  final words = {
    for (final word in query.toLowerCase().split(RegExp('[^a-z0-9]+')))
      if (word.length > 1 && !const {'the', 'to', 'of', 'and'}.contains(word))
        // "clips" also finds "clip".
        word.length > 3 && word.endsWith('s')
            ? word.substring(0, word.length - 1)
            : word,
  };
  final scores = <String, int>{};
  for (final MapEntry(key: name, value: about) in descriptions.entries) {
    if (name == 'find_tools' || name == 'call_tool') continue;
    final text = about.toLowerCase();
    var score = query.trim().toLowerCase() == name ? 100 : 0;
    for (final word in words) {
      if (name.contains(word)) score += 4;
      if (text.contains(word)) score += 1;
    }
    if (score > 0) scores[name] = score;
  }
  final found = scores.keys.toList()
    ..sort((a, b) {
      final byScore = scores[b]!.compareTo(scores[a]!);
      return byScore != 0 ? byScore : a.compareTo(b);
    });
  return {
    'total': found.length,
    'tools': [for (final name in found.take(limit)) toolSummary(name)],
  };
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
        'assetId': soundAsset,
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
  if (rule['type'] case final List types) {
    if (value == null && types.contains('null')) return;
    rule = {...rule, 'type': types.firstWhere((t) => t != 'null')};
  }
  if (rule['oneOf'] != null) {
    if (value is! Map || !commands.containsKey(value['action'])) invalid();
    final args = Map<String, dynamic>.from(value)..remove('action');
    validate(args, commands[value['action']]!);
    return;
  }
  switch (rule['type']) {
    case 'object':
      if (value is! Map) invalid();
      // The inner arguments of call_tool are checked against that tool.
      if (rule['additionalProperties'] == true) return;
      final props = rule['properties'] as Json;
      for (final key in rule['required']) {
        if (!value.containsKey(key)) throw FormatException('Missing $key');
      }
      for (final key in value.keys) {
        if (!props.containsKey(key)) {
          final name = '$key';
          throw FormatException(
            'Invalid $field: "${name.length > 40 ? '${name.substring(0, 40)}…' : name}" is not accepted. Allowed: ${props.keys.join(', ')}.',
          );
        }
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
  // Fields that are null on success in some states.
  const text = {
        'type': ['string', 'null'],
      },
      maybeObject = {
        'type': ['object', 'null'],
      },
      maybeInt = {
        'type': ['integer', 'null'],
      },
      maybeNumber = {
        'type': ['number', 'null'],
      };
  const saved = {
    'savedRevision': intType,
    'currentRevision': intType,
    'dirty': flag,
    'lastSavedAt': text,
    'saveError': text,
  };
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
        'toolCount': intType,
        'toolList': list,
        'permissions': obj,
        'unsupported': list,
        'active': maybeObject,
      },
      if (n == 'find_tools') ...{'total': intType, 'tools': list},
      if (detailTools.contains(n)) ...{
        'changed': obj,
        'createdIds': list,
        'beforeMs': intType,
        'afterMs': intType,
        'preview': flag,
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
        'locale': text,
        'reason': text,
        'segments': list,
        'beats': list,
        'requestedMs': intType,
        'coveredMs': intType,
        'partial': flag,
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
      if (mediaToolNames.contains(n)) ...mediaResponseFields(n),
      if (projectV2.contains(n)) ...{
        'assets': list,
        // A clip can point at a missing asset.
        'asset': maybeObject,
        'clip': obj,
        'rightClip': obj,
        'replacedClip': obj,
        'clips': list,
        'groups': list,
        'group': maybeObject,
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
        ...saved,
      },
      if (n == 'update_publish_texts') 'problems': obj,
      if (n == 'get_project_metadata') 'publishTexts': obj,
      if (projectMetadataTools.contains(n)) ...{
        'title': str,
        'name': str,
        'description': str,
        'tags': list,
        'preview': flag,
        'previous': obj,
        'proposed': obj,
        ...saved,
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
        'customThumbnailPath': str,
        'assetId': str,
        'width': intType,
        'height': intType,
        'preview': flag,
        ...saved,
      },
      if (exports.contains(n)) ...{
        'widthPx': intType,
        'heightPx': intType,
        'durationMs': intType,
        'estimatedBytes': intType,
        'operationId': str,
        'progress': {'type': 'number'},
        'error': text,
        'targetLufs': maybeNumber,
        'destination': str,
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
        ...saved,
      },
      if (n.contains('silence') ||
          n.contains('operation') ||
          n == 'exclude_silence_segment') ...{
        'operationId': str,
        'proposalId': str,
        'sections': list,
        'removedMs': intType,
        'progress': {'type': 'number'},
        'result': maybeObject,
        'error': text,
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
        'selection': list,
        'bytes': maybeInt,
        ...saved,
      },
      if ([
        'list_projects',
        'get_recent_projects',
        'search_projects',
      ].contains(n))
        'projects': list,
      if (n == 'get_active_project') 'project': maybeObject,
      if (snapshots.contains(n)) ...{
        'snapshot': obj,
        'other': obj,
        'snapshotId': str,
        'name': str,
        'created': str,
      },
      if (exports.contains(n) ||
          n.contains('operation') ||
          n.contains('analysis'))
        'state': str,
    },
  };
}
