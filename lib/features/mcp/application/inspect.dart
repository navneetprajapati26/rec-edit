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
    final clipProject = e.isMultiClipProject;
    var state = _shownEdit(e);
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
          workspaceState.presets[a['name']] ?? invalid('Unknown preset');
      final error = presetError(preset);
      if (error != null) invalid(error);
      applyPresetToEdit(state, preset);
    }
    if (original && clipProject) {
      final shown = _pictureAt(state, e.position);
      final assetId = a['assetId'] as String? ?? shown?.assetId;
      if (assetId == null) {
        invalid('Pass assetId: there is no picture at the playhead.');
      }
      state = _originalState(state, assetId);
      if (shown?.assetId == assetId) a['timestampMs'] ??= shown!.sourceMs;
    } else if (original) {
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
      // Its edited times are those of the timeline that was analyzed.
      if (e.previewEdit != null) {
        invalid('Restore the preview first: preview_edits with restore true.');
      }
      if (e.operation?.result?['revision'] != e.revision) {
        invalid('The timeline changed. Analyze silence again.');
      }
      final List edited = row['edited'];
      final scan = Inspection(e, state, {
        'startMs': edited.first,
        'endMs': edited.last,
        'maximumWidth': a['maximumWidth'] ?? 480,
        'source': _watchedSource(state),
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
        a['timestampMs'] ?? min(e.position, inspect.effectiveDuration - 1);
    if (n == 'get_before_after_frame') {
      if (original || pos >= inspect.effectiveDuration) {
        invalid('Use edited time for comparison');
      }
      final Json before;
      final int src;
      if (clipProject) {
        final shown = _pictureAt(state, pos);
        if (shown == null) invalid('There is no picture at that time.');
        before = _originalState(state, shown.assetId);
        src = shown.sourceMs;
      } else {
        src = inspect.timeline.sourceAt(pos);
        before = {
          ...state,
          'ranges': [
            [0, e.project['duration']],
          ],
          'layout': e.project['initialLayout'] ?? builtins()[tutorial],
        };
      }
      final first = await Inspection(
        e,
        before,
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

/// The recorded screen at [ms] of a project with clips, or the picture in front.
({String assetId, int sourceMs})? _pictureAt(Json state, int ms) =>
    pictureSourceAt(state, ms, role: 'screen') ?? pictureSourceAt(state, ms);

/// A project with clips showing only the whole source of [assetId], uncut.
Json _originalState(Json state, String assetId) {
  final asset = assetsOf(state).where((a) => a['id'] == assetId).firstOrNull;
  if (asset == null) invalid('Asset not found: $assetId');
  final roles = <Object?>{};
  final clips = [
    for (final c in clipsOf(state))
      if (isClipOf(c, assetId) && !isAudioClip(c) && roles.add(c['sourceRole']))
        {
          ...c,
          'groupId': null,
          'sourceStartMs': 0,
          'sourceEndMs': asset['mediaDurationMs'],
          'timelineStartMs': 0,
          'timelineEndMs': asset['mediaDurationMs'],
        },
  ];
  if (clips.isEmpty) invalid('Asset $assetId has no picture on the timeline.');
  return {...state, 'clips': clips, 'groups': const <Json>[]};
}
