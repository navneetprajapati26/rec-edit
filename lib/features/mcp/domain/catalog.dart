import '../../editor/domain/commands.dart';
import '../../editor/domain/track_model.dart';
import 'media_catalog.dart';

typedef Spec = Map<String, dynamic>;
const flag = {'type': 'boolean'};
const string = {'type': 'string', 'maxLength': 128, 'minLength': 1};
Spec choice(List<String> values) => {...string, 'enum': values};
Spec number(num a, num b) => {'type': 'number', 'minimum': a, 'maximum': b};
Spec intField(int a, int b) => {...number(a, b), 'type': 'integer'};
Spec array(Spec item, [int max = 500, int min = 1]) => {
  'type': 'array',
  'items': item,
  'minItems': min,
  'maxItems': max,
};
Spec fields(Spec props, [List<String> required = const []]) => {
  'type': 'object',
  'properties': props,
  'required': required,
  'additionalProperties': false,
};
final time = intField(0, 864000000), positive = intField(1, 864000000);
final mode = choice(['edited', 'original']);
final soundAsset = <String, dynamic>{
  ...string,
  'description':
      'Which asset to listen to, when several are heard. Default: the recorded microphone, else the first one heard.',
};
final originalTime = <String, dynamic>{
  'timelineMode': mode,
  'assetId': {
    ...string,
    'description':
        'Whose source time "original" means, when the timeline uses several assets.',
  },
};
final source = choice(['screen', 'webcam', 'composite']);
final extent = intField(32, 3840);
final range = fields({'start': time, 'end': positive}, ['start', 'end']);
final patch = fields({
  for (final n in ['width', 'height', 'x', 'y']) n: number(-8192, 8192),
  'unit': choice(['pixels', 'normalized', 'percent']),
  'scale': number(.01, 10),
  'relative': flag,
  'alignment': choice(alignments),
  'margin': number(0, 8192),
  'shape': choice(['rounded', 'rectangle', 'circle']),
  for (final n in ['mirror', 'locked', 'fill', 'visible']) n: flag,
  for (final n in ['borderWidth', 'cornerRadius', 'padding'])
    n: number(0, 8192),
  'backgroundColor': string,
  'borderColor': string,
  'opacity': number(0, 1),
  'crop': array(number(0, .99), 4, 4),
});
final changes = fields({
  'canvas': fields({
    'width': intField(64, 8192),
    'height': intField(64, 8192),
    'backgroundColor': string,
    'gradient': string,
  }),
  'screen': patch,
  'webcam': patch,
});
final commands = <String, Spec>{
  'update_layout': fields({'changes': changes}, ['changes']),
  'set_background_color': fields({'color': string}, ['color']),
  'set_webcam_size': fields({'width': positive, 'height': positive}, ['width']),
  'set_webcam_shape': fields(
    {
      'shape': choice(['rounded', 'circle', 'rectangle']),
    },
    ['shape'],
  ),
  'align_webcam': fields(
    {'alignment': choice(alignments), 'margin': time},
    ['alignment'],
  ),
  'apply_layout_preset': fields(
    {
      'name': string,
      'resetFrames': {
        ...flag,
        'description':
            'Also clear frames set by hand on clips, so they use the preset. Default false.',
      },
      'changeCanvas': {
        ...flag,
        'description':
            'Also change the canvas of a timeline with clips to the preset size. Default false.',
      },
    },
    ['name'],
  ),
  for (final k in [
    'reset_layout',
    'reset_timeline_edits',
    'reset_audio_settings',
    'mute_audio',
    'unmute_audio',
  ])
    k: fields({}),
  'set_audio_volume': fields({'volume': number(0, 1)}, ['volume']),
  for (final k in ['trim_start', 'trim_end'])
    k: fields({'durationMs': positive}, ['durationMs']),
  for (final k in ['trim_video', 'remove_range', 'restore_removed_range'])
    k: fields(
      {
        'start': time,
        'end': positive,
        if (k != 'restore_removed_range') ...originalTime,
      },
      ['start', 'end'],
    ),
  for (final k in ['remove_ranges', 'keep_only_ranges'])
    k: fields({'ranges': array(range), ...originalTime}, ['ranges']),
  'split_at_timestamp': fields(
    {'timestampMs': time, ...originalTime},
    ['timestampMs'],
  ),
  for (final k in ['add_marker', 'update_marker'])
    k: fields(
      {
        'timestampMs': time,
        ...originalTime,
        'label': string,
        if (k == 'update_marker') 'markerId': string,
      },
      ['timestampMs', if (k == 'update_marker') 'markerId'],
    ),
  'remove_marker': fields({'markerId': string}, ['markerId']),
  'remove_silence': fields({
    'minimumDurationMs': intField(500, 60000),
    'threshold': number(-90, -10),
    'staticThreshold': number(0, .05),
  }),
};
final frameArgs = <String, dynamic>{
  'source': source,
  ...originalTime,
  'maximumWidth': extent,
  'maximumHeight': extent,
  'imageFormat': choice(['png', 'jpeg']),
  'imageQuality': number(0, 1),
  'includeEditingOverlays': flag,
  'proposalId': string,
};
final intervalArgs = <String, dynamic>{
  'startMs': time,
  'endMs': positive,
  'intervalMs': positive,
  'maximumFrames': intField(1, 24),
};
final exportArgs = <String, dynamic>{
  'filename': string,
  'width': intField(64, 8192),
  'height': intField(64, 8192),
  'fps': intField(1, 120),
  'mbps': intField(1, 200),
  'codec': choice(['H.264', 'HEVC']),
  'omitAudio': flag,
  'selected': flag,
  'targetLufs': {
    'type': ['number', 'null'],
    'minimum': -30,
    'maximum': -8,
    'description':
        'Loudness of the whole export, for example -14 for YouTube. null keeps the original level.',
  },
  'destination': {
    ...choice(['ask', 'folder']),
    'description':
        'ask opens the save dialog. folder saves without a question in the export folder the user approved.',
  },
};
const images = {
  'get_video_frame',
  'get_original_frame',
  'get_composited_frame',
  'get_frame_at_playhead',
  'get_video_frames',
  'get_frames_in_range',
  'get_before_after_frame',
  'get_video_contact_sheet',
  'get_layout_preview',
  'get_project_thumbnail',
  'get_representative_frames',
  'get_snapshot_preview',
  'get_layout_preset_preview',
  'preview_export',
};
const graphs = {
  'get_timeline_screenshot',
  'get_waveform_image',
  'get_editor_screenshot',
  'get_timeline_overview',
};
const visual = {
  'analyze_video_activity',
  'detect_static_segments',
  'detect_scene_changes',
  'compare_video_frames',
  'get_visual_activity_timeline',
};
const capture = {
  'get_available_displays',
  'get_available_windows',
  'get_available_cameras',
  'get_available_microphones',
  'get_recording_configuration',
  'set_recording_configuration',
  'start_preview',
  'stop_preview',
  'get_recording_status',
  'start_recording',
  'stop_recording',
};
const global = {
  'find_tools',
  'call_tool',
  'get_application_status',
  'get_available_capabilities',
  'search_projects',
  'get_recent_projects',
  'list_layout_presets',
  'get_layout_preset',
  ...capture,
};
const playback = {
  'play_video',
  'pause_video',
  'stop_playback',
  'toggle_playback',
  'seek_forward',
  'seek_backward',
  'seek_to_timestamp',
  'play_selected_range',
  'set_preview_playback_speed',
  'get_playback_status',
  'set_preview_zoom',
  'fit_preview_to_window',
  'set_preview_quality',
  'select_layer',
  'select_timeline_track',
  'switch_workspace',
  'show_properties_panel',
  'show_timeline_panel',
  'select_time_range',
  'clear_selection',
  'mark_in_point',
  'mark_out_point',
};
const presetWrites = {
  'save_current_layout_as_preset',
  'set_default_layout_preset',
  'duplicate_layout_preset',
  'rename_layout_preset',
  'update_layout_preset',
};
const exports = {
  'get_export_configuration',
  'get_export_presets',
  'get_supported_export_formats',
  'get_export_estimate',
  'set_export_configuration',
  'export_video',
  'get_export_progress',
  'cancel_export',
  'get_export_result',
  'reveal_exported_video',
};
const readouts = {
  'get_current_layout',
  'get_canvas_properties',
  'get_all_layers',
  'get_screen_properties',
  'get_webcam_properties',
  'get_background_properties',
  'get_layout_constraints',
  'get_timeline_tracks',
  'get_timeline_segments',
  'get_timeline_selection',
  'get_current_playhead',
  'get_remaining_duration',
  'get_removed_ranges',
  'get_retained_ranges',
  'get_timeline_markers',
  'get_undo_history',
  'get_audio_properties',
  'get_audio_levels',
  'get_audio_waveform',
  'get_audio_statistics',
  'get_silence_segments',
  'get_audio_analysis_status',
  'get_project_metadata',
  'get_project_media_sources',
  'get_project_storage_usage',
  'get_project_edit_history',
  'list_project_snapshots',
};
const snapshots = {
  'create_project_snapshot',
  'get_project_snapshot',
  'restore_project_snapshot',
  'compare_project_snapshots',
};
const projectActions = {
  'open_recording_library',
  'close_project',
  'save_project_as',
  'rename_project',
  'duplicate_project',
  'add_project_to_favorites',
  'remove_project_from_favorites',
};
const narration = {
  'get_project_script',
  'set_project_script',
  'analyze_speech',
  'get_transcript',
  'get_narration_segments',
};
const visuals = <String>{
  'begin_visual_upload',
  'append_visual_chunk',
  'commit_visual_upload',
  'abort_visual_upload',
  'import_visual_clip',
  'list_visual_clips',
  'place_visual_clip',
  'update_visual_clip',
  'remove_visual_clip',
  'propose_visual_plan',
  'get_sync_preview',
};
const projectV2Reads = <String>{
  'list_tracks',
  'list_project_assets',
  'get_clip_details',
  'list_timeline_clips',
  'list_clip_groups',
  'validate_timeline',
  'list_asset_folders',
};
const projectV2Assets = <String>{
  'create_ai_placeholder',
  'batch_create_placeholders',
  'commit_asset_upload',
};
const trackEdits = <String>{
  'add_track',
  'update_track',
  'reorder_track',
  'delete_track',
};
const projectV2Edits = <String>{
  ...trackEdits,
  'add_clip_to_timeline',
  'move_clip',
  'update_clip',
  'split_clip',
  'remove_clip',
  'replace_clip_asset',
  'group_clips',
  'ungroup_clips',
  'update_group',
  'create_asset_folder',
  'update_asset_folder',
  'delete_asset_folder',
  'update_asset',
  'delete_asset',
};
const projectMetadataTools = <String>{
  'update_project_metadata',
  'update_publish_texts',
};
const thumbnailTools = <String>{
  'begin_thumbnail_upload',
  'append_thumbnail_chunk',
  'commit_thumbnail_upload',
  'abort_thumbnail_upload',
  'set_project_thumbnail',
  'set_thumbnail_from_asset',
  'clear_project_thumbnail',
};
const projectV2 = <String>{
  ...projectV2Reads,
  ...projectV2Assets,
  ...projectV2Edits,
};
/// The tools advertised by default. Every other tool stays callable by name or
/// through call_tool, and find_tools describes it.
const coreTools = <String>{
  'get_application_status',
  'list_projects',
  'open_project',
  'get_active_project',
  'save_project',
  'find_tools',
  'call_tool',
  'get_timeline',
  'list_timeline_clips',
  'list_project_assets',
  ...mediaToolNames,
  'set_thumbnail_from_asset',
  'update_publish_texts',
  'begin_visual_upload',
  'append_visual_chunk',
  'commit_asset_upload',
  'add_clip_to_timeline',
  'move_clip',
  'update_clip',
  'split_clip',
  'remove_clip',
  'add_track',
  'update_track',
  'update_layout',
  'apply_layout_preset',
  'execute_edit_plan',
  'apply_edit_plan',
  'suggest_silence_cuts',
  'apply_edits',
  'analyze_speech',
  'get_transcript',
  'get_operation_status',
  'get_video_frame',
  'get_video_contact_sheet',
  'undo_edit',
  'create_project_snapshot',
  'restore_project_snapshot',
  'validate_timeline',
  'set_export_configuration',
  'export_video',
  'get_export_progress',
};

const _planTools = {
  'execute_edit_plan',
  'restore_project_snapshot',
  'set_background_image',
  'ripple_delete',
  'split_at_playhead',
};

/// Edits that answer with what changed, or with everything for detail "full".
final detailTools = <String>{
  ...commands.keys,
  ..._planTools,
  'apply_edit_plan',
  ...trackEdits,
  'add_clip_to_timeline',
  'move_clip',
  'update_clip',
  'split_clip',
  'remove_clip',
  'replace_clip_asset',
  'group_clips',
  'ungroup_clips',
  'update_group',
  'place_visual_clip',
  'update_visual_clip',
  'remove_visual_clip',
  'propose_visual_plan',
};

/// Tools that change nothing in a project, its files or the app's settings.
bool isReadOnlyTool(String n) =>
    n == 'find_tools' ||
    n == 'preview_export' ||
    n == 'suggest_silence_cuts' ||
    const [
      'get_',
      'list_',
      'search_',
      'validate_',
      'compare_',
      'inspect_',
      'detect_',
      'analyze_',
    ].any(n.startsWith);

/// Tools that delete something. call_tool can reach them, so it counts too.
bool isDestructiveTool(String n) =>
    n.startsWith('delete_') ||
    n == 'clear_project_thumbnail' ||
    n == 'call_tool';

/// Calling again with the same arguments changes nothing more.
bool isIdempotentTool(String n) =>
    n.startsWith('analyze_') || n == 'suggest_silence_cuts'
    ? false // Each call starts a new job.
    : isReadOnlyTool(n) ||
          // A relative layout change moves further each time.
          n.startsWith('update_') && n != 'update_layout' ||
          const [
            'set_',
            'stop_',
            'show_',
            'select_',
            'clear_',
            'cancel_',
            'mute_',
            'unmute_',
            'reset_',
          ].any(n.startsWith) ||
          const {
            'open_project',
            'save_project',
            'close_project',
            'open_recording_library',
            'pause_video',
            'play_video',
            'seek_to_timestamp',
            'switch_workspace',
            'fit_preview_to_window',
            'add_project_to_favorites',
            'remove_project_from_favorites',
          }.contains(n);

final visualMimeType = choice(['video/mp4', 'video/quicktime', 'video/x-m4v']);
final uploadMimeType = choice([
  ...visualMimeType['enum'],
  'audio/mp4',
  'audio/mpeg',
  'audio/wav',
]);
final thumbnailMimeType = choice(['image/png', 'image/jpeg', 'image/webp']);
final folderOnNonEmpty = choice([
  'move_to_root',
  'move_to_parent',
  'move_to_folder',
  'reject_if_non_empty',
  'delete_unreferenced',
]);
final visualOrigin = choice(['ai_generated', 'imported']);
final visualFitMode = choice(['fit', 'fill']);
const trackIdField = {
  ...string,
  'description': 'Track id from list_tracks.',
};
const clipTrack = {
  'type': 'string',
  'minLength': 1,
  'maxLength': 500,
  'description':
      'Deprecated, use trackId. A track name, or main, screen, camera, overlay or audio. Accepted only when exactly one track matches.',
};
const visualLabel = {'type': 'string', 'minLength': 1, 'maxLength': 120};
const visualPrompt = {'type': 'string', 'minLength': 0, 'maxLength': 2000};
const v2Label = {'type': 'string', 'minLength': 1, 'maxLength': 200};
const v2Prompt = {'type': 'string', 'minLength': 0, 'maxLength': 8000};
const v2Ref = {'type': 'string', 'minLength': 1, 'maxLength': 512};
const v2Color = {'type': 'string', 'minLength': 0, 'maxLength': 9};
const projectTag = {'type': 'string', 'minLength': 1, 'maxLength': 100};
const projectDescription = {'type': 'string', 'minLength': 0, 'maxLength': 5000};
final clipLayerOverride = fields(
  {
    'x': number(0, 16384),
    'y': number(0, 16384),
    'width': number(1, 16384),
    'height': number(1, 16384),
    'fill': flag,
    'radius': number(0, 16384),
    'shape': choice(['rounded', 'rectangle', 'circle']),
    'visible': flag,
    'mirror': flag,
    'locked': flag,
    'matte': string,
    'border': number(0, 16384),
    'borderColor': string,
    'padding': number(0, 16384),
    'opacity': number(0, 1),
    'crop': array(number(0, 0.99), 4, 4),
  },
  ['x', 'y', 'width', 'height'],
);
const visualChunkData = {'type': 'string', 'minLength': 1, 'maxLength': 87384};
const visualInlineData = {'type': 'string', 'minLength': 1, 'maxLength': 65536};
final visualPlacementProps = <String, dynamic>{
  'clipId': string,
  'timelineStartMs': time,
  'timelineEndMs': positive,
  'sourceStartMs': time,
  'sourceEndMs': positive,
  'fitMode': visualFitMode,
  'muted': flag,
  'volume': number(0, 1),
  'label': visualLabel,
  'prompt': visualPrompt,
  'transcriptRef': string,
};
final visualPlacement = fields(
  visualPlacementProps,
  ['clipId', 'timelineStartMs'],
);
final extraTools = <String>{
  ...images,
  ...graphs,
  ...visual,
  ...global,
  ...playback,
  ...presetWrites,
  ...exports,
  ...readouts,
  ...snapshots,
  ...projectActions,
  ...narration,
  ...visuals,
  ...projectV2,
  ...projectMetadataTools,
  ...thumbnailTools,
  ...mediaToolNames,
  ...commands.keys.where(
    (n) => !['trim_video', 'remove_ranges', 'remove_silence'].contains(n),
  ),
  'execute_edit_plan',
  'split_at_playhead',
  'ripple_delete',
  'exclude_silence_segment',
  'set_background_image',
  'apply_edit_plan',
  'inspect_silence',
};

Spec extendedSchema(String n) {
  if (mediaToolNames.contains(n)) return mediaToolSchema(n);
  final args = <String, dynamic>{if (!global.contains(n)) 'projectId': string};
  final required = args.keys.toList();
  void need(String key, Spec type) {
    args[key] = type;
    required.add(key);
  }

  if (images.contains(n) || visual.contains(n)) {
    args.addAll(frameArgs);
    if (n == 'get_video_frames' || n == 'compare_video_frames') {
      need(
        'timestamps',
        array(
          time,
          n == 'compare_video_frames' ? 2 : 24,
          n == 'compare_video_frames' ? 2 : 1,
        ),
      );
    } else if (visual.contains(n) ||
        [
          'get_frames_in_range',
          'get_representative_frames',
          'get_video_contact_sheet',
        ].contains(n)) {
      args.addAll(intervalArgs);
      if (visual.contains(n)) {
        args.addAll({
          'threshold': number(0, 1),
          'maximumFrames': intField(2, 240),
        });
      }
      if (n == 'get_video_contact_sheet') {
        args.addAll({'columns': intField(1, 8), 'rows': intField(1, 8)});
      }
    } else {
      args['timestampMs'] = time;
      if (n == 'get_video_frame') required.add('timestampMs');
    }
  }
  if (graphs.contains(n)) {
    args.addAll({
      'startMs': time,
      'endMs': positive,
      'width': intField(480, 2400),
      'height': intField(200, 1600),
      for (final k in [
        'Waveform',
        'Thumbnails',
        'Markers',
        'Cuts',
        'SilenceSuggestions',
        'Playhead',
        'Image',
      ])
        'include$k': flag,
    });
  }
  if (commands.containsKey(n)) {
    args.addAll(commands[n]!['properties']);
    required.addAll(List<String>.from(commands[n]!['required']));
  }
  if (n == 'execute_edit_plan') {
    need(
      'commands',
      array({
        'oneOf': [
          for (final entry in commands.entries)
            fields(
              {
                'action': choice([entry.key]),
                ...entry.value['properties'],
              },
              ['action', ...entry.value['required']],
            ),
        ],
      }, 32),
    );
  }
  if (n == 'apply_edit_plan') need('proposalId', string);
  if (n == 'get_available_capabilities') {
    args['includeSchemas'] = {
      ...flag,
      'description': 'Also return the description and arguments of each tool.',
    };
  }
  if (n == 'find_tools') {
    need('query', {
      ...string,
      'description': 'Words for what you want to do, such as "group clips".',
    });
    args['limit'] = intField(1, 10);
  }
  if (n == 'call_tool') {
    need('name', {...string, 'description': 'A tool name from find_tools.'});
    args['arguments'] = {
      'type': 'object',
      'description': 'The arguments that tool describes.',
      'additionalProperties': true,
    };
  }
  if (detailTools.contains(n)) {
    args['detail'] = {
      ...choice(['changes', 'full']),
      'description':
          'changes (default) returns only what changed. full also returns the complete state before and after.',
    };
  }
  if (n == 'inspect_silence') {
    args.addAll({'index': time, 'maximumWidth': extent});
  }
  if (n == 'exclude_silence_segment') need('index', time);
  if (commands.containsKey(n) || _planTools.contains(n)) {
    args.addAll({'previewOnly': flag, 'includeImage': flag, 'revision': time});
  }
  if (['search_projects', 'get_recent_projects'].contains(n)) {
    args.addAll({'query': string, 'offset': time, 'limit': intField(1, 100)});
  }
  if ([
    'rename_project',
    'save_project_as',
    'get_layout_preset',
    'get_layout_preset_preview',
    'create_project_snapshot',
    ...presetWrites,
  ].contains(n)) {
    need('name', string);
  }
  if (['rename_layout_preset', 'duplicate_layout_preset'].contains(n)) {
    need('newName', string);
  }
  if ([
    'restore_project_snapshot',
    'get_project_snapshot',
    'compare_project_snapshots',
    'get_snapshot_preview',
  ].contains(n)) {
    need('snapshotId', string);
  }
  if (n == 'compare_project_snapshots') need('otherId', string);
  if (n == 'set_project_script') {
    need('text', {'type': 'string', 'minLength': 0, 'maxLength': 40000});
    args.addAll({'previewOnly': flag, 'revision': time});
  }
  if (n == 'analyze_speech') {
    args.addAll({
      'start': time,
      'end': positive,
      'locale': string,
      'assetId': soundAsset,
    });
  }
  if (n == 'get_transcript') {
    args['includeCut'] = flag;
  }
  if (n == 'get_narration_segments') {
    args.addAll({'includeScriptAlignment': flag, 'includeEnergy': flag});
  }
  if (n == 'begin_visual_upload') {
    need('mimeType', uploadMimeType);
    need('expectedBytes', intField(1, 52428800));
    args['label'] = visualLabel;
  }
  if (n == 'append_visual_chunk') {
    need('uploadId', string);
    need('offset', intField(0, 52428800));
    need('dataBase64', visualChunkData);
  }
  if (n == 'commit_visual_upload') {
    need('uploadId', string);
    args.addAll({
      'origin': visualOrigin,
      'prompt': visualPrompt,
      'transcriptRef': string,
    });
  }
  if (n == 'abort_visual_upload') {
    need('uploadId', string);
  }
  if (n == 'import_visual_clip') {
    need('mimeType', visualMimeType);
    need('dataBase64', visualInlineData);
    args.addAll({
      'label': visualLabel,
      'origin': visualOrigin,
      'prompt': visualPrompt,
      'transcriptRef': string,
    });
  }
  if (n == 'place_visual_clip') {
    args.addAll(visualPlacementProps);
    required.addAll(['clipId', 'timelineStartMs']);
    args.addAll({'previewOnly': flag, 'revision': time});
  }
  if (n == 'update_visual_clip') {
    args.addAll(visualPlacementProps);
    required.add('clipId');
    args.addAll({'previewOnly': flag, 'revision': time});
  }
  if (n == 'remove_visual_clip') {
    need('clipId', string);
    args.addAll({'previewOnly': flag, 'revision': time});
  }
  if (n == 'propose_visual_plan') {
    need('clips', array(visualPlacement, 50, 1));
    args.addAll({
      'replaceExisting': flag,
      'previewOnly': flag,
      'revision': time,
    });
  }
  if (n == 'get_sync_preview') {
    args.addAll({
      'clipId': string,
      'maximumWidth': intField(64, 1280),
      'paddingMs': intField(0, 5000),
    });
  }
  if (n == 'get_clip_details') need('clipId', string);
  if (n == 'list_timeline_clips') {
    args.addAll({'trackId': trackIdField, 'track': clipTrack});
  }
  if (n == 'add_track') {
    need('kind', choice(['video', 'audio']));
    args.addAll({
      'name': v2Label,
      'index': {
        ...intField(0, maxTracks),
        'description':
            'Place in the final top-to-bottom list, kept within tracks of its kind. Default: front for video, last for audio.',
      },
      'previewOnly': flag,
      'revision': time,
    });
  }
  if (n == 'update_track') {
    need('trackId', trackIdField);
    args.addAll({
      'name': v2Label,
      'color': {
        ...v2Color,
        'description': 'Hex color. An empty string clears it.',
      },
      for (final k in ['locked', 'hidden', 'muted', 'solo', 'syncLock'])
        k: flag,
      'height': intField(minTrackHeight, maxTrackHeight),
      'previewOnly': flag,
      'revision': time,
    });
  }
  if (n == 'reorder_track') {
    need('trackId', trackIdField);
    need('index', {
      ...intField(0, maxTracks),
      'description':
          'Place in the final top-to-bottom list. 0 is the front. Kept within tracks of the same kind.',
    });
    args.addAll({'previewOnly': flag, 'revision': time});
  }
  if (n == 'delete_track') {
    need('trackId', trackIdField);
    args.addAll({
      'deleteClips': {
        ...flag,
        'description': 'Must be true when the track has clips.',
      },
      'previewOnly': flag,
      'revision': time,
    });
  }
  if (n == 'create_ai_placeholder') {
    need('label', v2Label);
    need('durationMs', positive);
    args.addAll({
      'width': intField(64, 8192),
      'height': intField(64, 8192),
      'prompt': v2Prompt,
      'scriptBeatRef': v2Ref,
      'transcriptRef': v2Ref,
      'previewOnly': flag,
      'revision': time,
    });
  }
  if (n == 'batch_create_placeholders') {
    need('placeholders', {
      'type': 'array',
      'minItems': 1,
      'maxItems': 50,
      'items': fields(
        {
          'label': v2Label,
          'durationMs': positive,
          'width': intField(64, 8192),
          'height': intField(64, 8192),
          'prompt': v2Prompt,
          'scriptBeatRef': v2Ref,
          'transcriptRef': v2Ref,
        },
        ['label', 'durationMs'],
      ),
    });
    args.addAll({
      'previewOnly': flag,
      'revision': time,
    });
  }
  if (n == 'commit_asset_upload') {
    need('uploadId', string);
    args.addAll({
      'origin': visualOrigin,
      'prompt': v2Prompt,
      'scriptBeatRef': v2Ref,
      'transcriptRef': v2Ref,
      'replaceClipId': string,
    });
  }
  if (n == 'add_clip_to_timeline') {
    need('assetId', string);
    args.addAll({
      'trackId': trackIdField,
      'track': clipTrack,
      'sourceRole': {
        ...choice(['screen', 'camera', 'audio', 'video']),
        'description':
            'Which stream of the asset to use. Default: the one that suits the track.',
      },
      'timelineStartMs': time,
      'sourceStartMs': time,
      'sourceEndMs': positive,
      'timelineEndMs': positive,
      'label': v2Label,
      'fitMode': visualFitMode,
      'muted': flag,
      'volume': number(0, 1),
      'previewOnly': flag,
      'revision': time,
    });
  }
  if (n == 'move_clip') {
    need('clipId', string);
    need('timelineStartMs', time);
    args.addAll({
      'trackId': trackIdField,
      'track': clipTrack,
      'moveGroup': flag,
      'previewOnly': flag,
      'revision': time,
    });
  }
  if (n == 'update_clip') {
    need('clipId', string);
    args.addAll({
      'label': v2Label,
      'fitMode': visualFitMode,
      'muted': flag,
      'volume': number(0, 1),
      'sourceStartMs': time,
      'sourceEndMs': positive,
      'timelineStartMs': time,
      'timelineEndMs': positive,
      'layerOverride': clipLayerOverride,
      'previewOnly': flag,
      'revision': time,
    });
  }
  if (n == 'split_clip') {
    need('clipId', string);
    need('timestampMs', time);
    args.addAll({
      'splitGroup': flag,
      'previewOnly': flag,
      'revision': time,
    });
  }
  if (n == 'remove_clip') {
    need('clipId', string);
    args.addAll({
      'deleteGroup': flag,
      'previewOnly': flag,
      'revision': time,
    });
  }
  if (n == 'replace_clip_asset') {
    need('clipId', string);
    need('assetId', string);
    args.addAll({'previewOnly': flag, 'revision': time});
  }
  if (n == 'group_clips') {
    need('clipIds', array(string, 100, 2));
    args.addAll({
      'name': v2Label,
      'color': v2Color,
      'previewOnly': flag,
      'revision': time,
    });
  }
  if (n == 'ungroup_clips') {
    need('groupId', string);
    args.addAll({'previewOnly': flag, 'revision': time});
  }
  if (n == 'update_group') {
    need('groupId', string);
    args.addAll({
      'name': v2Label,
      'color': v2Color,
      'previewOnly': flag,
      'revision': time,
    });
  }
  if (n == 'create_asset_folder') {
    need('name', string);
    args.addAll({
      'parentId': string,
      'previewOnly': flag,
      'revision': time,
    });
  }
  if (n == 'update_asset_folder') {
    need('folderId', string);
    args.addAll({
      'name': string,
      'parentId': string,
      'moveToRoot': flag,
      'previewOnly': flag,
      'revision': time,
    });
  }
  if (n == 'delete_asset_folder') {
    need('folderId', string);
    args.addAll({
      'onNonEmpty': folderOnNonEmpty,
      'moveContentsTo': string,
      'previewOnly': flag,
      'revision': time,
    });
  }
  if (n == 'update_asset') {
    need('assetId', string);
    args.addAll({
      'label': v2Label,
      'folderId': string,
      'moveToRoot': flag,
      'prompt': v2Prompt,
      'scriptBeatRef': v2Ref,
      'transcriptRef': v2Ref,
      'previewOnly': flag,
      'revision': time,
    });
  }
  if (n == 'delete_asset') {
    need('assetId', string);
    args.addAll({
      'previewOnly': flag,
      'revision': time,
    });
  }
  if (n == 'update_project_metadata') {
    args.addAll({
      'title': string,
      'name': string,
      'description': projectDescription,
      'tags': array(projectTag, 50, 0),
      'addTags': array(projectTag, 50, 0),
      'removeTags': array(projectTag, 50, 0),
      'previewOnly': flag,
      'revision': time,
    });
  }
  if (n == 'update_publish_texts') {
    Spec words(int max, String about) => {
      'type': 'string',
      'maxLength': max,
      'description': about,
    };
    args.addAll({
      'youTube': fields({
        'title': words(100, 'Short and searchable. No < or >.'),
        'description': words(5000, 'Plain text with line breaks. No < or >.'),
        'tags': array(projectTag, 50, 0),
      }),
      'instagram': fields({
        'caption': words(2200, 'Caption of the Reel, with up to 30 hashtags in it. Links are not clickable.'),
      }),
      'linkedIn': fields({
        'title': words(200, 'Shown on the video.'),
        'text': words(3000, 'Text of the post, with a few hashtags in it.'),
      }),
      'useProjectText': {
        ...array(choice(['youTube', 'instagram', 'linkedIn']), 3, 0),
        'description': 'Platforms that follow the title, description and tags of the project again.',
      },
      'previewOnly': flag,
      'revision': time,
    });
  }
  if (n == 'begin_thumbnail_upload') {
    need('mimeType', thumbnailMimeType);
    need('expectedBytes', intField(1, 10485760));
  }
  if (n == 'append_thumbnail_chunk') {
    need('uploadId', string);
    need('offset', intField(0, 10485760));
    need('dataBase64', visualChunkData);
  }
  if (n == 'commit_thumbnail_upload' || n == 'abort_thumbnail_upload') {
    need('uploadId', string);
  }
  if (n == 'set_project_thumbnail') {
    need('mimeType', thumbnailMimeType);
    need('dataBase64', visualInlineData);
  }
  if (n == 'set_thumbnail_from_asset') need('assetId', string);
  if (n == 'clear_project_thumbnail') {
    args.addAll({
      'previewOnly': flag,
      'revision': time,
    });
  }
  if (n == 'set_export_configuration') args.addAll(exportArgs);
  if (n == 'select_time_range') {
    need('start', time);
    need('end', positive);
    args.addAll(originalTime);
  }
  if (['seek_to_timestamp', 'mark_in_point', 'mark_out_point'].contains(n)) {
    args['timestampMs'] = time;
    args.addAll(originalTime);
    if (n == 'seek_to_timestamp') required.add('timestampMs');
  }
  if (['seek_forward', 'seek_backward'].contains(n)) {
    args['durationMs'] = positive;
  }
  if (n == 'set_preview_playback_speed') need('speed', number(.5, 2));
  if (n == 'set_preview_zoom') need('zoom', number(.25, 2));
  if (n == 'set_preview_quality') need('height', intField(360, 1080));
  if (n == 'switch_workspace') {
    need('workspace', choice(['Editing', 'Layout', 'Audio', 'Recording']));
  }
  if (n == 'select_layer' || n == 'select_timeline_track') {
    need('layer', choice(['layout', 'screen', 'camera', 'audio']));
  }
  if (n.startsWith('show_')) need('visible', flag);
  if (n == 'set_recording_configuration') {
    args.addAll({
      for (final k in ['Display', 'Window', 'Camera', 'Microphone']) k: string,
    });
  }
  return fields(args, required);
}
