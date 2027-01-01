import 'package:material_ui/material_ui.dart';

import '../domain/catalog.dart';
import '../domain/media_catalog.dart';
import '../domain/tools.dart';

/// What a client may do with one permission.
enum McpAccess { allow, ask, off }

/// Permissions shown together. [rights] are indexes into `rights`.
typedef PermissionGroup = ({
  String title,
  IconData icon,
  List<int> rights,
});

const permissionGroups = <PermissionGroup>[
  (
    title: 'Projects',
    icon: Icons.folder_outlined,
    rights: [0, 18, 13],
  ),
  (
    title: 'Timeline and clips',
    icon: Icons.content_cut_rounded,
    rights: [2, 3, 4, 22, 21],
  ),
  (
    title: 'Layout',
    icon: Icons.dashboard_customize_outlined,
    rights: [10, 16],
  ),
  (
    title: 'Sound and script',
    icon: Icons.graphic_eq_rounded,
    rights: [1, 11, 20, 19],
  ),
  (
    title: 'Pictures',
    icon: Icons.image_outlined,
    rights: [5, 6, 7, 8, 9, 17],
  ),
  (
    title: 'Playback, recording and export',
    icon: Icons.play_circle_outline_rounded,
    rights: [12, 15, 14],
  ),
];

/// One line about each entry of `rights`, in the same order.
const permissionHints = [
  'Details, timeline, clips and script. Every tool needs this.',
  'Volume levels, waveform and silent parts',
  'Suggest edits without changing the project',
  'Show a suggested edit in the editor',
  'Cut, trim, split, undo and redo',
  'The small project picture',
  'Still frames from the video',
  'Frames from before your edits',
  'Frames that show your camera',
  'Find still parts and scene changes',
  'Move and style the screen, camera and background',
  'Volume and mute',
  'Play, seek, select and zoom',
  'Save, rename, copy, snapshots and thumbnail',
  'Export settings and MP4 files',
  'List devices, start and stop recording',
  'Save and rename layout presets',
  'Pictures of the timeline and waveform',
  'List and open every project, when the entire library is shared',
  'Replace the script text',
  'Transcribe speech on this device',
  'Upload and place generated videos',
  'Tracks, clips, groups, assets and folders',
];

const _layoutTools = {
  'update_layout',
  'set_background_image',
  'set_background_color',
  'align_webcam',
  'set_webcam_size',
  'set_webcam_shape',
  'reset_layout',
  'apply_layout_preset',
};

/// The permissions [tool] can ask for, for display only: `Integration` decides.
/// Some depend on the arguments. The optional image of an edit preview, which
/// also needs [6, 8], is left out.
Set<int> rightsFor(String tool) {
  final needed = _specificRights(tool);
  return needed.isEmpty ? const {0} : needed;
}

Set<int> _specificRights(String n) {
  if (mediaToolNames.contains(n)) return mediaToolRights(n);
  if (capture.contains(n)) return {15};
  if (playback.contains(n)) return {12};
  if (presetWrites.contains(n)) return {16};
  if (projectActions.contains(n)) return {13};
  if (projectV2Assets.contains(n)) return {22};
  if (projectV2Edits.contains(n)) return {2, 22};
  if (projectMetadataTools.contains(n)) return {2, 13};
  if (visual.contains(n)) return {7, 8, 9};
  if (images.contains(n)) {
    return {if (n == 'get_project_thumbnail') 5, 6, 7, 8};
  }
  if (graphs.contains(n)) {
    return {1, 17, if (n != 'get_waveform_image') ...[6, 7, 8]};
  }
  if (thumbnailTools.contains(n)) {
    return {if (n == 'clear_project_thumbnail') 2, 13, 22};
  }
  if (exports.contains(n)) {
    return {
      if (!['get_export_progress', 'get_export_result'].contains(n)) 14,
    };
  }
  if (readouts.contains(n)) {
    return {if (n.contains('audio') || n.contains('silence')) 1};
  }
  switch (n) {
    case 'list_projects' ||
        'get_recent_projects' ||
        'search_projects' ||
        'open_project':
      return {18};
    case 'save_project' || 'create_project_snapshot':
      return {13};
    case 'analyze_silence':
      return {1};
    case 'suggest_silence_cuts':
      return {1, 2};
    case 'inspect_silence':
      return {1, 6, 7, 9};
    case 'trim_video' || 'remove_ranges' || 'exclude_silence_segment':
      return {2};
    case 'preview_edits':
      return {3};
    case 'apply_edits' || 'undo_edit' || 'redo_edit':
      return {4};
    case 'get_operation_status' || 'cancel_operation':
      return {1, 20};
    case 'analyze_speech' || 'get_transcript' || 'get_narration_segments':
      return {20};
    case 'set_project_script':
      return {2, 19};
    case 'begin_visual_upload' ||
        'append_visual_chunk' ||
        'abort_visual_upload':
      return {21, 22};
    case 'commit_visual_upload' || 'import_visual_clip':
      return {21};
    case 'place_visual_clip' ||
        'update_visual_clip' ||
        'remove_visual_clip' ||
        'propose_visual_plan':
      return {2, 21};
    case 'get_sync_preview':
      return {6, 8};
    case 'execute_edit_plan' || 'apply_edit_plan':
      return {1, 2, 4, 7, 9, 10, 11};
    case 'restore_project_snapshot':
      return {2, 4, 10, 11};
    case 'split_at_playhead' || 'ripple_delete':
      return {2, 4};
  }
  if (_layoutTools.contains(n)) return {2, 10};
  if (commands.containsKey(n)) return {2, n.contains('audio') ? 11 : 4};
  return const {};
}

/// Tool names by permission, sorted. A tool that needs several is in each.
final Map<int, List<String>> toolsByRight = () {
  final result = <int, List<String>>{};
  for (final tool in descriptions.keys.toList()..sort()) {
    for (final right in rightsFor(tool)) {
      (result[right] ??= []).add(tool);
    }
  }
  return result;
}();
