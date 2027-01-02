part of 'integration.dart';

extension Control on Integration {
  /// Asks the user once. "Always allow" runs [always], or by default turns on
  /// applying edits without asking; it never ends calls already in progress.
  Future<void> confirm(
    String question,
    String details, {
    void Function()? always,
    bool canAlwaysAllow = true,
  }) async {
    final c = screen ?? libraryContext;
    if (c == null || !c.mounted) invalid('No visible RECedit window');
    // Applying without asking needs "Apply timeline changes", as in Settings.
    final onAlways = !canAlwaysAllow
        ? null
        : always ??
              (access.allowed.contains(4)
                  ? () => notifier._keepAutomatic(true)
                  : null);
    final String? answer;
    var expired = false;
    final navigator = Navigator.of(c, rootNavigator: true);
    final route = DialogRoute<String>(
      context: c,
      themes: InheritedTheme.capture(from: c, to: navigator.context),
      builder: (ctx) => AlertDialog(
        title: Text(question),
        content: Text(details),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'reject'),
            child: const Text('Reject'),
          ),
          if (onAlways != null)
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'always'),
              child: const Text('Always allow'),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, 'approve'),
            child: const Text('Approve'),
          ),
        ],
      ),
    );
    _prompting = true;
    _rejectWaiting(
      'RECedit is waiting for the user to answer a question in the app. Ask them to answer it, then try again.',
    );
    // The client gives up after two minutes, so a late answer must not change
    // anything. The time also runs while a hidden window draws nothing.
    final timer = Timer(const Duration(seconds: 110), () {
      expired = true;
      if (route.isActive) navigator.removeRoute(route);
    });
    try {
      answer = await navigator.push(route);
    } finally {
      timer.cancel();
      _prompting = false;
    }
    if (expired) {
      invalid(
        'Permission denied. The user did not answer in RECedit in time. Ask them to look at the app, then try again.',
      );
    }
    if (answer == 'always') {
      onAlways!();
      notifier._accessWidened();
    } else if (answer != 'approve') {
      invalid('Permission denied. The user rejected this request in RECedit.');
    }
  }

  Future<void> authorize(Set<int> permissions, String name) async {
    final asked = <int>{};
    for (final permission in permissions) {
      if (access.allowed.contains(permission) || granted.contains(permission)) {
        continue;
      }
      if (!access.ask.contains(permission)) _denied(permission);
      asked.add(permission);
    }
    if (asked.isNotEmpty) {
      final generation = epoch;
      await confirm(
        'Allow $name?',
        [for (final permission in asked) rights[permission]].join('\n'),
        always: () => notifier._keepAllowed(asked),
        // Starting a recording would still ask next time.
        canAlwaysAllow: name != 'start_preview' && name != 'start_recording',
      );
      if (epoch != generation) invalid('Access changed');
      granted.addAll(permissions);
    }
  }

  Future<Json> extended(String n, Json a) async {
    if (n == 'get_available_capabilities' || n == 'get_application_status') {
      return {
        'application': 'RECedit',
        'version': 7,
        'tools': advertisedTools(showAll: access.showAllTools),
        'toolCount': descriptions.length,
        'moreTools':
            'Use find_tools to look up any other tool, and call_tool to run it.',
        if (a['includeSchemas'] == true)
          'toolList': [
            for (final name in advertisedTools(showAll: access.showAllTools))
              toolSummary(name),
          ],
        'timebase': 'edited milliseconds unless original selected',
        'active': editor == null || !permits(editor!.id)
            ? null
            : details(editor!),
        'unsupported': ['rotation', 'anchor', 'shadow'],
        'independentLayers':
            editor != null &&
            permits(editor!.id) &&
            editor!.project['flattened'] == false,
        'supportsMultiClipProjects':
            capabilities?.supportsMultiClipProjects ?? true,
        'permissions': {
          for (final (i, r) in rights.indexed)
            r: access.allowed.contains(i)
                ? 'allowed'
                : access.ask.contains(i)
                ? 'ask'
                : 'disabled',
        },
      };
    }
    if (n == 'find_tools') return findTools(a['query'], a['limit'] ?? 10);
    if (n == 'list_layout_presets') {
      return {
        'names': workspaceState.presets.keys.toList(),
        'default': workspaceState.defaultPreset,
        'presets': [
          for (final entry in workspaceState.presets.entries)
            {
              'name': entry.key,
              'builtIn': builtins().containsKey(entry.key),
              'width': entry.value['width'],
              'height': entry.value['height'],
              'slots': [
                for (final s in slotsOf(entry.value))
                  _publicSlot(s)..remove('frame'),
              ],
            },
        ],
      };
    }
    if (n == 'get_layout_preset') {
      final preset =
          workspaceState.presets[a['name']] ?? invalid('Unknown preset');
      return {
        'layout': clone(preset)..remove('slots'),
        'slots': [for (final s in slotsOf(preset)) _publicSlot(s)],
      };
    }
    if (n == 'search_projects' || n == 'get_recent_projects') {
      final list =
          projects
              .where(
                (p) => p['name'].toString().toLowerCase().contains(
                  (a['query'] ?? '').toLowerCase(),
                ),
              )
              .toList()
            ..sort((x, y) => y['modified'].compareTo(x['modified']));
      return {
        'total': list.length,
        'projects': list.skip(a['offset'] ?? 0).take(a['limit'] ?? 12).toList(),
      };
    }
    if (capture.contains(n)) {
      await authorize({15}, n);
      // One question is enough when the permission itself was just asked.
      if (!access.neverAsks &&
          !granted.contains(15) &&
          (n == 'start_preview' || n == 'start_recording')) {
        final generation = epoch;
        // Recording without a question needs "Allow all" in Settings.
        await confirm(
          'Allow ${n.replaceAll('_', ' ')}?',
          'RECedit will use the selected screen, camera and microphone.',
          canAlwaysAllow: false,
        );
        if (epoch != generation) invalid('Access changed');
      }
      if (recorder == null) invalid('Open New Recording first');
      return recorder!(n, a);
    }
    final e = editor;
    if (e == null || e.id != a['projectId']) {
      invalid('Open this authorized project first');
    }
    final version = e.revision, generation = epoch;
    if (n == 'get_export_progress' || n == 'get_export_result') {
      return _exportState(e);
    }
    if (n == 'cancel_export') {
      return _cancelExport(e, n);
    }
    if (n == 'get_project_script') {
      final script = e.projectScript;
      final text = script['text'] as String;
      final trimmed = text.trim();
      final wordCount = trimmed.isEmpty
          ? 0
          : trimmed.split(RegExp(r'\s+')).length;
      return {
        'projectId': e.id,
        'revision': e.revision,
        'script': script,
        'hasScript': trimmed.isNotEmpty,
        'wordCount': wordCount,
      };
    }
    if (n == 'get_transcript') {
      await authorize({20}, n);
      final cache = e.cachedTranscript;
      if (cache == null) {
        return {
          'projectId': e.id,
          'revision': e.revision,
          'available': false,
          'locale': '',
          'reason':
              'No speech analysis run for this project yet. Call analyze_speech first.',
          'includeCut': a['includeCut'] == true,
          'segments': const <Json>[],
        };
      }
      final includeCut = a['includeCut'] == true;
      final mapped = e.mapSpeech(e.cachedSpeechSegments());
      final segments = includeCut
          ? mapped
          : [
              for (final s in mapped)
                if (s['inEditedTimeline'] == true) s,
            ];
      return {
        'projectId': e.id,
        'revision': e.revision,
        'available': cache['available'],
        'locale': cache['locale'],
        'reason': cache['reason'],
        ..._speechCoverage(cache),
        'includeCut': includeCut,
        'segments': segments,
      };
    }
    if (n == 'get_narration_segments') {
      await authorize({20}, n);
      final cache = e.cachedTranscript;
      if (cache == null) {
        return {
          'projectId': e.id,
          'revision': e.revision,
          'available': false,
          'locale': '',
          'reason':
              'No speech analysis run for this project yet. Call analyze_speech first.',
          'beats': const <Json>[],
        };
      }
      final includeScriptAlignment = a['includeScriptAlignment'] ?? true;
      final includeEnergy = a['includeEnergy'] ?? true;
      final mapped = e.mapSpeech(e.cachedSpeechSegments());
      final active = [
        for (final s in mapped)
          if (s['inEditedTimeline'] == true) s,
      ];
      final scriptText = includeScriptAlignment
          ? (e.projectScript['text'] as String)
          : null;
      var beats = buildNarrationBeats(active, scriptText: scriptText);
      if (!includeEnergy) {
        beats = [
          for (final b in beats) Json.from(b)..remove('energyPeak'),
        ];
      }
      return {
        'projectId': e.id,
        'revision': e.revision,
        'available': cache['available'],
        'locale': cache['locale'],
        'reason': cache['reason'],
        ..._speechCoverage(cache),
        'beats': beats,
      };
    }
    if (n == 'list_visual_clips') {
      return listVisualClips(e, version);
    }
    if (projectV2Reads.contains(n)) {
      return readProjectV2(e, n, a, version);
    }
    if (e.externalBusy || e.transition || e.scrubbing || e.history.grouping) {
      invalid('Editor busy. Try again in a few seconds.');
    }
    if (visuals.contains(n)) {
      return handleVisual(e, n, a, version, generation);
    }
    if (mediaToolNames.contains(n)) {
      return handleMedia(e, n, a, version, generation);
    }
    if (projectV2Assets.contains(n) || projectV2Edits.contains(n)) {
      return handleProjectV2(e, n, a, version, generation);
    }
    if (n == 'update_publish_texts') {
      return handlePublishTexts(e, n, a, version, generation);
    }
    if (projectMetadataTools.contains(n)) {
      return handleProjectMetadata(e, n, a, version, generation);
    }
    if (thumbnailTools.contains(n)) {
      return handleThumbnail(e, n, a, version, generation);
    }
    if (n == 'set_project_script') {
      final bool preview = a['previewOnly'] ?? true;
      await authorize({preview ? 2 : 19}, n);
      if (a['revision'] != null && a['revision'] != version) {
        invalid('Stale revision');
      }
      final previousText = e.projectScript['text'] as String;
      final proposedText = a['text'] as String;
      if (!preview) {
        if (generation != epoch || editor != e || e.revision != version) {
          invalid('Stale project or permissions');
        }
        await e.setProjectScript(proposedText);
      }
      return {
        'projectId': e.id,
        'revision': e.revision,
        'previousText': previousText,
        'proposedText': proposedText,
        'preview': preview,
      };
    }
    if (n == 'analyze_speech') {
      await authorize({20}, n);
      if (e.blocked) invalid('Editor busy. Restore the preview first.');
      return e.analyzeSpeech(a, remote: true).status;
    }
    if (images.contains(n) ||
        graphs.contains(n) ||
        visual.contains(n) ||
        n == 'inspect_silence') {
      final result = await inspect(e, n, a);
      if (editor != e || generation != epoch || e.revision != version) {
        invalid('Stale inspection');
      }
      return {
        'projectId': e.id,
        'revision': version,
        'timelineMode': n == 'get_original_frame'
            ? 'original'
            : a['timelineMode'] ?? 'edited',
        'source': n == 'inspect_silence'
            ? 'screen'
            : ['get_composited_frame', 'preview_export'].contains(n)
            ? 'composite'
            : a['source'] ?? 'composite',
        ...result,
      };
    }
    if (playback.contains(n)) {
      await authorize({12}, n);
      return controlPlayback(e, n, a);
    }
    if (readouts.contains(n)) {
      if (n.contains('audio') || n.contains('silence')) await authorize({1}, n);
      if (n == 'list_project_snapshots') {
        return {
          'snapshots': [
            for (final s in snapshotsFor(e))
              {'id': s['id'], 'name': s['name'], 'created': s['created']},
          ],
        };
      }
      if (n == 'get_audio_analysis_status' || n == 'get_silence_segments') {
        return e.operation?.status ?? {'state': 'idle'};
      }
      if (n.startsWith('get_audio_')) {
        if (e.waveformOutdated && e.hasAudioTrack) {
          await e.refreshWaveform();
        }
        final peaks = e.peaks;
        final v2Audio = e.activeAudioClips;
        final firstAsset = v2Audio.isEmpty
            ? null
            : e.assetById(v2Audio.first['assetId'] as String? ?? '');
        final channels = ((e.project['channels'] as num?)?.toInt() ?? 0) > 0
            ? e.project['channels']
            : ((firstAsset?['channels'] as num?)?.toInt() ?? 0);
        final sampleRate = ((e.project['audioRate'] as num?)?.toDouble() ?? 0) > 0
            ? e.project['audioRate']
            : ((firstAsset?['audioRate'] as num?)?.toDouble() ?? 0);
        final audioDuration = e.isMultiClipProject
            ? e.duration
            : ((e.project['duration'] as int?) ?? 0);
        final sampleMs = audioDuration > 0
            ? (e.isMultiClipProject
                      ? e.position
                      : e.timeline.sourceAt(e.position))
                  .clamp(0, audioDuration)
            : 0;
        return {
          'channels': channels,
          'sampleRate': sampleRate,
          'volume': e.edit['volume'],
          'muted': e.edit['muted'],
          'timebase': e.isMultiClipProject ? 'edited ms' : 'source ms',
          'duration': audioDuration,
          'audioClipCount': v2Audio.length,
          if (peaks.isNotEmpty && audioDuration > 0) ...{
            'peak': peaks.reduce(max),
            'meanPeak': peaks.reduce((a, b) => a + b) / peaks.length,
            'current':
                peaks[min(
                  peaks.length - 1,
                  max(0, sampleMs * peaks.length ~/ audioDuration),
                )],
          },
          if (n == 'get_audio_waveform') 'peaks': peaks,
        };
      }
      if (n.contains('layout') ||
          n.contains('properties') ||
          n == 'get_all_layers') {
        return {
          'layout': e.layout,
          'tracks': _publicTracks(e.tracks, e.clips),
          'width': e.canvasWidth,
          'height': e.canvasHeight,
          'flattened': e.project['flattened'],
          'maxDimension': 8192,
          'minDimension': 64,
          'maxAspect': 3,
          'units': 'canvas pixels',
          'revision': version,
        };
      }
      final result = await _execute('get_timeline', a);
      return {
        ...result,
        ...details(e),
        if (n == 'get_project_metadata') 'publishTexts': publishTexts(e.project),
        'markers': e.edit['markers'] ?? [],
        'playheadMs': e.position,
        'remainingMs': max(0, e.duration - e.position),
        'selection': [e.markIn, e.markOut],
        'locked': e.view.locks.toList(),
        'undo': e.history.undoStack.length,
        'redo': e.history.redoStack.length,
        'bytes': projects.where((v) => v['id'] == e.id).firstOrNull?['bytes'],
      };
    }
    if (n == 'exclude_silence_segment') {
      await authorize({2}, n);
      if (e.blocked ||
          e.proposal == null ||
          a['index'] >= e.proposal!.cuts.length) {
        invalid('Invalid proposal index');
      }
      e.proposal!.excluded.add(a['index']);
      e.refresh();
      return e.proposal!.json;
    }
    if (projectActions.contains(n)) {
      await authorize({13}, n);
      if (n == 'close_project' || n == 'open_recording_library') {
        if (close == null) invalid('Editor unavailable');
        await close!();
        return {'closed': true};
      }
      if (n.contains('favorites')) {
        await workspace.star(e.id, n.startsWith('add'));
        return {'favorite': workspaceState.favorite(e.id)};
      }
      await e.flush();
      final rename = n == 'rename_project';
      final id = await workspace.api.manage(
        e.id,
        rename ? LibraryAction.rename : LibraryAction.duplicate,
        a['name'] ?? '',
      );
      if (rename) {
        e.project['name'] = a['name'];
        e.refresh();
      }
      if (n == 'save_project_as') {
        await workspace.api.manage(id, LibraryAction.rename, a['name']);
      }
      await workspace.reload();
      return {'projectId': id};
    }
    if (presetWrites.contains(n)) {
      await authorize({16}, n);
      final String name = a['name'];
      if (n == 'set_default_layout_preset') {
        if (!workspaceState.presets.containsKey(name)) {
          invalid('Unknown preset');
        }
        await workspace.setting('preset', name);
      } else {
        final String next = a['newName'] ?? name;
        if (builtins().containsKey(next) ||
            workspaceState.presets.containsKey(next) &&
                n != 'update_layout_preset') {
          invalid('Choose an unused custom name');
        }
        final original = workspaceState.presets[name];
        if ((a['newName'] != null || n == 'update_layout_preset') &&
            original == null) {
          invalid('Unknown preset');
        }
        if (n == 'rename_layout_preset' && builtins().containsKey(name)) {
          invalid('Built-in preset');
        }
        final preset = a['newName'] == null ? e.currentPreset() : original!;
        final error = presetError(preset);
        if (error != null) invalid(error);
        await workspace.preset(
          next,
          preset,
          previous: n == 'rename_layout_preset' ? name : null,
        );
      }
      return {
        'names': workspaceState.presets.keys.toList(),
        'default': workspaceState.defaultPreset,
      };
    }
    if (n == 'create_project_snapshot') {
      await authorize({13}, n);
      final item = {
        'name': a['name'],
        'id': uniqueId(),
        'created': DateTime.now().toIso8601String(),
        'edit': clone(e.edit),
        'export': clone(e.exportConfig),
      };
      final previous = snapshotsFor(e);
      if (previous.length >= 50) invalid('Snapshot limit reached');
      await workspace.setting('snapshots-${e.id}', [item, ...previous]);
      return {
        'snapshotId': item['id'],
        'id': item['id'],
        'name': item['name'],
        'created': item['created'],
      };
    }
    if (n == 'get_project_snapshot' || n == 'compare_project_snapshots') {
      return {
        'snapshot': snapshot(e, a['snapshotId']),
        if (a['otherId'] != null) 'other': snapshot(e, a['otherId']),
      };
    }
    _requireEditable(e);
    if (exports.contains(n)) {
      await authorize({14}, n);
      if (n == 'set_export_configuration') {
        final next = {...e.exportConfig, ...a}
          ..remove('projectId')
          ..remove('destination');
        if (a['destination'] != null) {
          final toFolder = a['destination'] == 'folder';
          if (toFolder && !await _hasExportFolder()) {
            invalid(
              'No export folder is approved or available. Ask the user to choose one in Settings → MCP integration, or use destination ask.',
            );
          }
          if (generation != epoch || editor != e) invalid('Access changed');
          next['toExportFolder'] = toFolder;
        }
        final reqW = a['width'] as int?;
        final reqH = a['height'] as int?;
        if (reqW != null && reqH != null) {
          final shortSide = min(reqW, reqH);
          if (!resolutions.containsKey(shortSide) &&
              (min(reqW, reqH) < 64 || max(reqW, reqH) > 8192)) {
            invalid('Invalid export dimensions: ${reqW}x$reqH');
          }
          next['height'] = resolutions.containsKey(shortSide) ? shortSide : 1080;
          next.remove('width');
        } else if (reqH != null && !resolutions.containsKey(reqH)) {
          final cw = e.canvasWidth;
          final ch = e.canvasHeight;
          // Accept portrait output height (e.g. 1920 for a 1080x1920 canvas).
          if (ch > cw && reqH == max(cw, ch) && resolutions.containsKey(cw)) {
            next['height'] = cw;
          } else {
            final tiers = resolutions.keys.join(', ');
            invalid(
              'Invalid resolution height ($reqH). Use a short-side tier ($tiers) or pass explicit width & height matching the canvas.',
            );
          }
        }
        if (RegExp(r'[/\\:]').hasMatch(next['filename'].toString())) {
          invalid('Invalid filename: cannot contain /, \\, or :');
        }
        e.exportConfig = next;
        e.refresh();
      }
      if (n == 'export_video') {
        if (e.exportConfig['selected'] &&
            e.markIn == null &&
            e.markOut == null) {
          invalid('Select a range first');
        }
        unawaited(e.exportJob());
        return _exportState(e);
      }
      if (n == 'reveal_exported_video') {
        if (e.exportStatus['state'] != 'completed') {
          invalid('Export not complete');
        }
        await e.api.editorCommand(EditorAction.revealExport, 0);
      }
      return {
        ...e.exportEstimate(e.exportConfig),
        'presets': {
          'YouTube': {
            'width': 1920,
            'height': 1080,
            'fps': 30,
            'mbps': 14,
            'codec': 'H.264',
          },
          'YouTube Shorts': {
            'width': 1080,
            'height': 1920,
            'fps': 30,
            'mbps': 12,
            'codec': 'H.264',
          },
          'Instagram Reels': {
            'width': 1080,
            'height': 1920,
            'fps': 30,
            'mbps': 10,
            'codec': 'H.264',
          },
          'Square (1:1)': {
            'width': 1080,
            'height': 1080,
            'fps': 30,
            'mbps': 10,
            'codec': 'H.264',
          },
        },
        'format': 'MP4',
        'codecs': ['H.264', 'HEVC'],
        'destination': e.exportConfig['toExportFolder'] == true
            ? 'folder'
            : 'ask',
      };
    }
    return plan(e, n, a);
  }

  Future<bool> _hasExportFolder() async =>
      capabilities?.supportsMediaFolders != false &&
      (await workspace.api.mediaFolder(MediaFolder.exports))?.available == true;

  void _requireEditable(EditorController e) {
    if (e.operation?.active == true) invalid(_analysisRunning);
    if (e.previewEdit != null) {
      invalid('Restore the preview first: preview_edits with restore true.');
    }
    if (e.blocked) invalid('Editor busy. Try again in a few seconds.');
  }

  /// Progress is the export's own: `editor.progress` also serves other work.
  Json _exportState(EditorController e) {
    final status = Json.from(e.exportStatus)
      // Files are named, never located.
      ..remove('path');
    final state = status['state'] ?? 'idle';
    return {
      ...status,
      'state': state,
      'progress': state == 'completed'
          ? 1.0
          : status['progress'] ?? (state == 'saving' ? e.progress : 0.0),
    };
  }

  /// How much sound was transcribed, how much of it holds speech, and whether
  /// some of the sound on the timeline was not transcribed yet.
  Json _speechCoverage(Json transcript) {
    var requested = 0, covered = 0;
    final segments = transcript['segments'] as List;
    for (final MapEntry(:key, value: spans)
        in (transcript['analyzedSpans'] as Map<String, List<Span>>).entries) {
      final spoken = SilenceRemovalService.merge(
        [
          for (final s in segments)
            if ((s['assetId'] ?? '') == key &&
                s['start'] >= 0 &&
                s['end'] > s['start'])
              [s['start'], s['end']],
        ],
        segments.fold(0, (last, s) => max(last, s['end'] as int)),
      );
      for (final r in spans) {
        requested += r.last - r.first;
        for (final s in spoken) {
          covered += max(0, min(s.last, r.last) - max(s.first, r.first));
        }
      }
    }
    return {
      'requestedMs': requested,
      'coveredMs': covered,
      'partial': transcript['partial'],
    };
  }

  Future<Json> _cancelExport(EditorController e, String name) async {
    await authorize({14}, name);
    if (e.exportStatus['state'] != 'saving') invalid('No running MCP export');
    await e.api.cancelExport();
    return {'cancelRequested': true};
  }

  /// Reads or cancels an analysis or export by id, also when queued or finished.
  Future<Json> _operation(EditorController e, String name, String id) async {
    final cancel = name == 'cancel_operation';
    final job = e.jobById(id);
    if (job != null) {
      await authorize({job.kind == 'speech' ? 20 : 1}, name);
      if (cancel && job.active) {
        if (!job.remote) invalid('Only the user can cancel this analysis.');
        e.cancelJob(id);
      }
      final result = job.result;
      final known = e.cachedTranscript;
      if (job.kind != 'speech' || result == null) return job.status;
      return {
        ...job.status,
        'result': {
          ...result,
          // Only the latest transcription says whether text is still missing.
          if (known?['assetId'] == result['assetId'])
            'partial': known?['partial'],
        },
      };
    }
    if (e.exportStatus['operationId'] == id) {
      if (cancel) await _cancelExport(e, name);
      return _exportState(e);
    }
    invalid(
      'Unknown operation. Ids are kept while the project is open: start the analysis again.',
    );
  }

  Future<Json> controlPlayback(EditorController e, String n, Json a) async {
    int position(int time) {
      if (a['timelineMode'] == 'original') {
        return e.editedAtSource(time, assetId: a['assetId']) ??
            invalid('This source time is not on the timeline');
      }
      if (time > e.duration) invalid('Time outside timeline');
      return time;
    }

    final v = e.view;
    switch (n) {
      case 'play_video':
        if (!e.playing) await e.command(EditorAction.playPause);
      case 'pause_video':
        if (e.playing) await e.command(EditorAction.playPause);
      case 'toggle_playback':
        await e.command(EditorAction.playPause);
      case 'stop_playback':
        e.seek(0);
      case 'seek_forward':
      case 'seek_backward':
        e.seek(
          e.position +
              (n == 'seek_forward' ? 1 : -1) *
                  (a['durationMs'] as int? ?? 5000),
        );
      case 'seek_to_timestamp':
        e.seek(position(a['timestampMs']));
      case 'mark_in_point':
      case 'mark_out_point':
        if (a['timestampMs'] != null) e.seek(position(a['timestampMs']));
        e.mark(n == 'mark_in_point');
      case 'clear_selection':
        e.clear();
      case 'select_time_range':
        final start = position(a['start']), end = position(a['end']);
        if (start >= end) invalid('Invalid selection');
        e.markIn = start;
        e.markOut = end;
      case 'play_selected_range':
        await e.playSection(e.markIn ?? 0, e.markOut ?? e.duration);
      case 'set_preview_playback_speed':
        e.speed = (a['speed'] as num).toDouble();
        await e.command(EditorAction.rate, e.speed);
      case 'set_preview_zoom':
        v.zoom = (a['zoom'] as num).toDouble();
      case 'fit_preview_to_window':
        v.zoom = 0;
      case 'set_preview_quality':
        await e.quality(a['height']);
      case 'select_layer':
        e.select(a['layer'] == 'audio' ? 'layout' : a['layer']);
      case 'select_timeline_track':
        v.track = a['layer'];
      case 'show_properties_panel':
        v.properties = a['visible'];
      case 'show_timeline_panel':
        v.timeline = a['visible'];
      case 'switch_workspace':
        if (a['workspace'] == 'Recording') {
          invalid('Open New Recording from the library');
        }
        v.switchTo(a['workspace']);
        e.showSilence = a['workspace'] == 'Audio';
    }
    e.refresh();
    return {
      'positionMs': e.position,
      'durationMs': e.duration,
      'playing': e.playing,
      'speed': e.speed,
      'quality': v.quality,
      'zoom': v.zoom,
      'selection': [e.markIn, e.markOut],
      'workspace': v.workspace,
    };
  }
}
