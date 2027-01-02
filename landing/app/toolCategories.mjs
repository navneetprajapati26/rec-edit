import tools from './tools.json' with {type:'json'};

// Every tool in tools.json belongs to exactly one category. The build stops when one is missing.
const definitions=[
  ['Timeline & cuts','Trim, split and remove parts of a take, or bring a removed part back.','Cut the first eight seconds and add a marker where the demo starts.',
    'get_timeline get_timeline_segments get_timeline_markers get_timeline_selection get_removed_ranges get_retained_ranges get_remaining_duration validate_timeline trim_video trim_start trim_end split_at_playhead split_at_timestamp remove_range remove_ranges ripple_delete keep_only_ranges restore_removed_range reset_timeline_edits add_marker update_marker remove_marker'],
  ['Silence, speech & audio','Find pauses, read the transcript, add spoken voice clips and adjust the sound.','Find pauses longer than two seconds, but keep the time I spend typing.',
    'analyze_silence get_silence_segments inspect_silence suggest_silence_cuts exclude_silence_segment analyze_speech get_transcript get_narration_segments get_audio_analysis_status get_audio_levels get_audio_properties get_audio_statistics get_audio_waveform get_waveform_image set_audio_volume mute_audio unmute_audio reset_audio_settings get_operation_status cancel_operation list_voices create_voice_clip'],
  ['Layout & canvas','Place the screen and webcam, change the background and reuse presets.','Switch this lesson to the Reels and Shorts layout and make the camera round.',
    'get_current_layout get_layout_constraints get_canvas_properties get_background_properties get_screen_properties get_webcam_properties get_all_layers update_layout reset_layout align_webcam set_webcam_shape set_webcam_size set_background_color set_background_image list_layout_presets get_layout_preset get_layout_preset_preview get_layout_preview apply_layout_preset save_current_layout_as_preset update_layout_preset rename_layout_preset duplicate_layout_preset set_default_layout_preset'],
  ['Tracks & clips','Add tracks, then move, split, group and replace the clips on them.','Move the intro clip to the start and group it with its title.',
    'get_timeline_tracks list_tracks add_track update_track reorder_track delete_track list_timeline_clips get_clip_details add_clip_to_timeline move_clip update_clip split_clip remove_clip replace_clip_asset list_clip_groups group_clips update_group ungroup_clips'],
  ['Assets, scripts & visuals','Organize media, attach a script and bring in clips made in other tools.','Read my script and reserve a slot for a visual at each main point.',
    'list_import_files import_files list_project_assets update_asset delete_asset commit_asset_upload list_asset_folders create_asset_folder update_asset_folder delete_asset_folder get_project_script set_project_script create_ai_placeholder batch_create_placeholders propose_visual_plan list_visual_clips import_visual_clip place_visual_clip update_visual_clip remove_visual_clip begin_visual_upload append_visual_chunk commit_visual_upload abort_visual_upload'],
  ['Frames & visual checks','Look at still frames, compare edits and spot scene changes.','Show me the frames around each cut so I can check nothing jumps.',
    'get_video_frame get_video_frames get_frame_at_playhead get_frames_in_range get_original_frame get_composited_frame get_before_after_frame get_representative_frames get_video_contact_sheet compare_video_frames get_sync_preview get_editor_screenshot get_timeline_screenshot get_timeline_overview analyze_video_activity get_visual_activity_timeline detect_scene_changes detect_static_segments'],
  ['Review, undo & history','Preview a batch of edits, apply it, undo it or return to a snapshot.','Preview all of these edits together before you change anything.',
    'preview_edits apply_edits execute_edit_plan apply_edit_plan undo_edit redo_edit get_undo_history get_project_edit_history create_project_snapshot list_project_snapshots get_project_snapshot get_snapshot_preview compare_project_snapshots restore_project_snapshot'],
  ['Recording','Choose a screen, camera and microphone, then start or stop a take.','Set up a recording of my main display with the webcam on.',
    'get_available_displays get_available_windows get_available_cameras get_available_microphones get_recording_configuration set_recording_configuration get_recording_status start_preview stop_preview start_recording stop_recording'],
  ['Export','Pick a size, estimate the file and render the finished video.','Export this at 1080p and tell me when it is ready.',
    'get_supported_export_formats get_export_presets get_export_configuration set_export_configuration get_export_estimate preview_export export_video get_export_progress get_export_result cancel_export reveal_exported_video'],
  ['Projects & library','Find, open, rename, duplicate and save projects, and set a thumbnail.','Open my latest recording and give it a clear name.',
    'list_projects search_projects get_recent_projects open_project close_project get_active_project get_project_details get_project_metadata update_project_metadata update_publish_texts get_project_media_sources get_project_storage_usage rename_project duplicate_project save_project save_project_as add_project_to_favorites remove_project_from_favorites open_recording_library get_project_thumbnail set_project_thumbnail set_thumbnail_from_asset clear_project_thumbnail begin_thumbnail_upload append_thumbnail_chunk commit_thumbnail_upload abort_thumbnail_upload'],
  ['Playback & workspace','Play, seek, select a range and arrange the editor window.','Play the section I selected at half speed.',
    'get_application_status get_available_capabilities find_tools call_tool get_playback_status get_current_playhead play_video pause_video stop_playback toggle_playback play_selected_range seek_to_timestamp seek_forward seek_backward set_preview_playback_speed set_preview_quality set_preview_zoom fit_preview_to_window mark_in_point mark_out_point select_time_range clear_selection select_layer select_timeline_track show_timeline_panel show_properties_panel switch_workspace'],
];

// Many registry descriptions only repeat the tool name and add shared technical notes.
// The page shows a readable name instead and keeps the one note a visitor can use.
function readable([name,description,permission]){
  const words=name.replaceAll('_',' ').replace(/\bai\b/,'AI');
  const generated=description.toLowerCase().startsWith(words.toLowerCase()+'. ');
  const note=description.includes('Preview only by default')?'Shows a preview before it changes anything.':description.includes('Returns encoded MCP image content')?'Returns images, not video.':'';
  return {name,label:words[0].toUpperCase()+words.slice(1),description:generated?note:description,permission};
}
const byName=new Map(tools.map(tool=>[tool[0],readable(tool)]));
const used=new Set();
export const categories=definitions.map(([title,body,prompt,names])=>({title,body,prompt,tools:names.split(' ').map(name=>{
  if(!byName.has(name)||used.has(name))throw new Error(`toolCategories.mjs: "${name}" is ${used.has(name)?'listed twice':'not in tools.json'}.`);
  used.add(name);
  return byName.get(name);
})}));
const missing=tools.map(([name])=>name).filter(name=>!used.has(name));
if(missing.length)throw new Error(`toolCategories.mjs: add a category for ${missing.join(', ')}.`);
export const toolCount=tools.length;
