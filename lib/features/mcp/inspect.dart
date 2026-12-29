part of 'integration.dart';

extension Inspect on Integration {
  Future<Json> inspect(EditorController e, String n, Json input) async {
    final a = clone(input);
    if (n == "inspect_silence") a["source"] = "screen";
    if (n == 'get_original_frame') a['timelineMode'] = 'original';
    if (n == 'get_project_thumbnail') {
      a['timestampMs'] = min(500, e.duration - 1);
      a['maximumWidth'] = 320;
    }
    if (n == 'get_frame_at_playhead') {
      a['timestampMs'] = min(e.position, e.duration - 1);
    }
    if (n == 'get_composited_frame' || n == 'preview_export') {
      a['source'] = 'composite';
    }
    final original = a['timelineMode'] == 'original';
    final command = images.contains(n);
    final state = clone(e.edit);
    if (e.previewEdit != null) state['ranges'] = e.previewEdit!.retained;
    if (a['proposalId'] != null) {
      final draft = e.drafts[a['proposalId']];
      if (draft == null) invalid('Unknown or stale proposal');
      state.addAll(clone(draft['edit']));
    }
    if (n == 'get_snapshot_preview') {
      state.addAll(clone(snapshot(e, a['snapshotId'])['edit']));
    }
    if (n == 'get_layout_preset_preview') {
      final preset =
          workspace.presets[a['name']] ?? invalid('Unknown preset');
      final error = presetError(preset);
      if (error != null) invalid(error);
      applyPresetToEdit(state, preset);
    }
    if (original) {
      state['ranges'] = [
        [0, e.project['duration']],
      ];
      replaceLayout(state, e.project['initialLayout'] ?? builtins()[tutorial]!);
    }
    final hasCamera = e.project['flattened'] != true;
    final source = a['source'] ?? 'composite';
    final graph = graphs.contains(n);
    final needsVisual =
        !graph ||
        n == 'get_editor_screenshot' ||
        n != 'get_waveform_image' && a['includeThumbnails'] != false;
    await authorize({
      if (graph) 17,
      if (graph && a['includeWaveform'] != false || n == 'inspect_silence') 1,
      if (n == 'get_project_thumbnail') 5,
      if (needsVisual && (command || graph || n == 'inspect_silence')) 6,
      if (needsVisual &&
          (original ||
              source != 'composite' ||
              n == 'get_before_after_frame' ||
              graph))
        7,
      if (needsVisual && hasCamera && (source != 'screen' || graph)) 8,
      if (visual.contains(n) || n == 'inspect_silence') 9,
    }, n);
    final inspect = Inspection(e, state, a);
    if (graph) {
      if (n == 'get_timeline_overview' && a['includeImage'] == false) {
        return _execute('get_timeline', a);
      }
      return {...await _execute('get_timeline', a), ...await inspect.graph(n)};
    }
    if (n == 'inspect_silence') {
      final rows = e.operation?.result?['sections'] ?? [];
      final int index = a['index'] ?? 0;
      if (index >= rows.length) invalid('Analyze silence first');
      final row = rows[index];
      final int start = e.timeline.editedAt(row['sourceStart'])!;
      final scan = Inspection(e, state, {
        'startMs': start,
        'endMs': start + row['duration'],
        'maximumWidth': a['maximumWidth'] ?? 480,
        'source': 'screen',
      });
      return {
        'section': row,
        'activity': await scan.activity(),
        ...await scan.images(scan.samples(3)),
      };
    }
    if (visual.contains(n)) {
      if (n == 'detect_scene_changes') a['threshold'] ??= .15;
      final result = await inspect.activity();
      if (n == 'detect_static_segments' || n == 'detect_scene_changes') {
        result['samples'] = (result['samples'] as List)
            .where((r) => r['static'] == (n == 'detect_static_segments'))
            .toList();
      }
      return result;
    }
    if (n == 'get_video_contact_sheet') return inspect.sheet();
    final int pos =
        a['timestampMs'] ?? min(e.position, inspect.timeline.duration - 1);
    if (n == 'get_before_after_frame') {
      if (original || pos >= inspect.timeline.duration) {
        invalid('Use edited time for comparison');
      }
      final src = inspect.timeline.sourceAt(pos);
      final first = await Inspection(
        e,
        {
          ...state,
          'ranges': [
            [0, e.project['duration']],
          ],
          'layout': e.project['initialLayout'] ?? builtins()[tutorial],
        },
        {...a, 'timelineMode': 'original'},
      ).images([src]);
      final second = await inspect.images([pos]);
      return {
        'frames': [...first['frames'], ...second['frames']],
        '_images': [...first['_images'], ...second['_images']],
      };
    }
    final times = n == 'get_video_frames'
        ? List<int>.from(a['timestamps'])
        : ['get_frames_in_range', 'get_representative_frames'].contains(n)
        ? inspect.samples(a['maximumFrames'] ?? 8)
        : [pos];
    return inspect.images(times);
  }
}
