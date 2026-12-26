part of 'integration.dart';

extension Plans on Integration {
  Future<Json> plan(EditorController e, String name, Json args) async {
    final version = e.revision, generation = epoch;
    final before = clone(e.edit);
    final changes = <Json>[];
    final bool applying = name == 'apply_edit_plan';
    final existing = e.drafts[args['proposalId']];
    if (applying && existing == null) invalid('Stale or unknown proposal');
    if (args['revision'] != null && args['revision'] != version) {
      invalid('Stale revision');
    }
    final draft = existing != null ? clone(existing['edit']) : clone(before);
    Json? restoredExport = existing?["export"];
    final bool preview = !applying && (args['previewOnly'] ?? true);
    final rightsNeeded = <int>{};
    if (existing != null) {
      rightsNeeded.addAll(List<int>.from(existing['rights']));
    }
    if (!applying) {
      final commandsList = name == 'execute_edit_plan'
          ? List<Json>.from(args['commands'])
          : <Json>[
              {'action': name, ...args},
            ];
      if (commandsList.length > 1 &&
          commandsList.any((c) => c['action'] == 'remove_silence') &&
          commandsList.where((c) => c['action'] == 'remove_silence').length >
              1) {
        invalid('One silence pass per plan');
      }
      for (final c in commandsList) {
        final String op = c['action'];
        if ([
          'update_layout',
          'set_background_image',
          'set_background_color',
          'align_webcam',
          'set_webcam_size',
          'set_webcam_shape',
          'reset_layout',
          'apply_layout_preset',
        ].contains(op)) {
          if (e.project['flattened']) invalid('Flattened recording');
          rightsNeeded.add(10);
        } else if (op.contains('audio')) {
          if (e.project['channels'] == 0) invalid('No microphone track');
          rightsNeeded.add(11);
        } else {
          if (e.view.locks.isNotEmpty) invalid('Linked tracks locked');
          rightsNeeded.add(4);
        }
        if (op == 'remove_silence') {
          rightsNeeded.addAll([1, 7, 9]);
        }
      }
      await authorize({2, ...rightsNeeded}, name);
      for (final c in commandsList) {
        final String op = c['action'];
        final t = Timeline(draft['ranges']);
        if (op == 'restore_project_snapshot') {
          final saved = snapshot(e, args['snapshotId']);
          restoredExport = clone(saved["export"]);
          draft
            ..clear()
            ..addAll(clone(saved['edit']));
        } else if (op == 'set_background_image') {
          final key = await workspace.api.chooseBackground();
          if (key == null) invalid('Cancelled');
          draft['layout']['imageID'] = key;
        } else if (op == 'remove_silence') {
          final request = AudioRequest(
            operation: uniqueId(),
            projectId: e.id,
            spans: [
              for (final r in t.ranges) AudioSpan(start: r.first, end: r.last),
            ],
            threshold: (c['threshold'] ?? -40) + 0.0,
            minimum: c['minimumDurationMs'] ?? 2000,
            before: 200,
            after: 250,
            pause: 300,
            adaptive: true,
          );
          final quiet = await e.api.analyzeAudio(request);
          final cuts = <Span>[];
          for (final q in quiet) {
            if (generation != epoch || e.revision != version || editor != e) {
              invalid('Stale operation');
            }
            final start = t.editedAt(q.start)!;
            final probe = Inspection(e, draft, {
              'source': 'screen',
              'startMs': start,
              'endMs': start + q.duration,
              'maximumFrames': min(40, max(3, q.duration ~/ 350)),
              'threshold': c['staticThreshold'] ?? .002,
            });
            final stats = await probe.activity();
            if ((stats['samples'] as List).every(
              (row) => row['static'] == true,
            )) {
              cuts.add([
                start + q.cutStart - q.start,
                start + q.cutEnd - q.start,
              ]);
            }
          }
          if (cuts.isNotEmpty) {
            draft['ranges'] = EditProposal(e.id, version, t, cuts, {}).retained;
          }
        } else {
          final cmd = op == 'split_at_playhead'
              ? {'action': 'split_at_timestamp', 'timestampMs': e.position}
              : op == 'ripple_delete'
              ? {
                  'action': 'remove_range',
                  'start': e.markIn ?? 0,
                  'end': e.markOut ?? e.duration,
                }
              : c;
          runEdit(draft, cmd, e.project['duration'], workspace.presets);
        }
        changes.add({
          'action': op,
          'beforeMs': t.duration,
          'afterMs': Timeline(draft['ranges']).duration,
        });
      }
    } else {
      await authorize(rightsNeeded, name);
    }
    if (name == 'restore_project_snapshot') {
      await authorize({10, 4, 11}, name);
      rightsNeeded.addAll([10, 4, 11]);
    }
    if (e.project['flattened'] != true) validateLayout(draft['layout']);
    final visualError = validateVisualClips(
      visualClipsOf(draft),
      (e.project['duration'] as int?) ?? 0,
    );
    if (visualError != null) invalid(visualError);
    if (Timeline(draft['ranges']).duration < 1) invalid('Empty timeline');
    final key = uniqueId();
    final result = <String, dynamic>{
      'projectId': e.id,
      'revision': version,
      'previous': before,
      'proposed': draft,
      'beforeMs': Timeline(before['ranges']).duration,
      'afterMs': Timeline(draft['ranges']).duration,
      'warnings': [],
      'commands': changes,
    };
    if (args['includeImage'] == true) {
      await authorize({6, if (!e.project['flattened']) 8}, name);
      result.addAll(
        await Inspection(
          e,
          draft,
          {},
        ).images([min(e.position, (result['afterMs'] as int) - 1)]),
      );
    }
    if (generation != epoch ||
        editor != e ||
        version != e.revision ||
        e.blocked) {
      invalid('Stale project or permissions');
    }
    if (preview) {
      if (e.drafts.length >= 12) e.drafts.remove(e.drafts.keys.first);
      e.drafts[key] = {
        'edit': draft,
        'rights': rightsNeeded.toList(),
        "export": restoredExport,
      };
      result['proposalId'] = key;
    } else {
      if (!automatic) {
        await confirm(
          'Apply $name to ${e.project["name"]}?',
          '${result["beforeMs"]} → ${result["afterMs"]} ms · one undo step',
        );
      }
      if (generation != epoch || editor != e || version != e.revision) {
        invalid('Stale project or permissions');
      }
      await e.commitDraft(draft, version);
      if (restoredExport != null) {
        e.exportConfig
          ..clear()
          ..addAll(restoredExport);
        e.refresh();
      }
      result['revision'] = e.revision;
    }
    return result;
  }

  List<Json> snapshotsFor(EditorController e) =>
      List<Json>.from(workspace.prefs['snapshots-${e.id}'] ?? []);
  Json snapshot(EditorController e, String id) =>
      snapshotsFor(e).where((x) => x['id'] == id).firstOrNull ??
      invalid('Unknown snapshot');
}

const _visualPublicFields = {
  'id',
  'label',
  'relativeMediaPath',
  'mediaDurationMs',
  'sourceStartMs',
  'sourceEndMs',
  'timelineStartMs',
  'timelineEndMs',
  'muted',
  'volume',
  'fitMode',
  'origin',
  'prompt',
  'transcriptRef',
};

const _maxVisualChunkBytes = 65536;
const _maxInlineVisualBytes = 49152;
const _maxSyncPreviewFrames = 12;

Json _sanitizeVisualClip(Json raw) {
  final out = <String, dynamic>{};
  for (final key in _visualPublicFields) {
    if (raw.containsKey(key) && raw[key] != null) {
      out[key] = raw[key];
    }
  }
  return out;
}

Uint8List _decodeStrictBase64(String input, {required int maxBytes}) {
  if (input.isEmpty || RegExp(r'\s').hasMatch(input)) {
    throw const FormatException('Invalid base64 payload');
  }
  final Uint8List decoded;
  try {
    decoded = base64Decode(input);
  } on FormatException {
    throw const FormatException('Invalid base64 payload');
  }
  if (decoded.isEmpty) {
    throw const FormatException('Empty base64 payload');
  }
  if (decoded.length > maxBytes) {
    throw FormatException('Decoded payload exceeds $maxBytes bytes');
  }
  return decoded;
}

String? _normalizeOptionalText(Object? value) {
  if (value is! String) return null;
  return value.isEmpty ? null : value;
}

Json _parseAndVerifyCommittedClip(String rawJson) {
  final dynamic decoded;
  try {
    decoded = jsonDecode(rawJson);
  } on FormatException {
    throw const FormatException('Invalid committed visual clip metadata');
  }
  if (decoded is! Map) {
    throw const FormatException('Invalid committed visual clip metadata');
  }
  final clip = _sanitizeVisualClip(Map<String, dynamic>.from(decoded));
  final id = clip['id'];
  final path = clip['relativeMediaPath'];
  final mediaDuration = clip['mediaDurationMs'];
  if (id is! String || id.isEmpty) {
    throw const FormatException('Committed visual clip missing id');
  }
  if (path is! String || !isValidVisualRelativePath(path)) {
    throw const FormatException('Invalid visual clip relativeMediaPath');
  }
  if (mediaDuration is! int || mediaDuration <= 0) {
    throw const FormatException('Committed visual clip has invalid duration');
  }
  clip['sourceStartMs'] ??= 0;
  clip['sourceEndMs'] ??= mediaDuration;
  clip['fitMode'] ??= 'fit';
  clip['origin'] ??= 'ai_generated';
  clip['muted'] ??= true;
  clip['volume'] = (clip['volume'] as num?)?.toDouble() ?? 0.0;
  return clip;
}

void _applyVisualOverrides(Json clip, Json spec) {
  if (spec['fitMode'] != null) clip['fitMode'] = spec['fitMode'];
  if (spec['muted'] != null) clip['muted'] = spec['muted'];
  if (spec['volume'] != null) clip['volume'] = (spec['volume'] as num).toDouble();
  if (spec['label'] != null) clip['label'] = spec['label'];
  if (spec.containsKey('prompt')) {
    final prompt = _normalizeOptionalText(spec['prompt']);
    if (prompt == null) {
      clip.remove('prompt');
    } else {
      clip['prompt'] = prompt;
    }
  }
  if (spec['transcriptRef'] != null) {
    clip['transcriptRef'] = spec['transcriptRef'];
  }
}

Json _buildPlacedVisualClip(Json base, Json spec) {
  final clip = _sanitizeVisualClip(clone(base));
  final mediaDuration = clip['mediaDurationMs'] as int;
  final sourceStart =
      (spec['sourceStartMs'] as int?) ?? (clip['sourceStartMs'] as int?) ?? 0;
  final sourceEnd =
      (spec['sourceEndMs'] as int?) ??
      (clip['sourceEndMs'] as int?) ??
      mediaDuration;
  final timelineStart = spec['timelineStartMs'] as int;
  final timelineEnd =
      (spec['timelineEndMs'] as int?) ??
      (timelineStart + (sourceEnd - sourceStart));
  clip['sourceStartMs'] = sourceStart;
  clip['sourceEndMs'] = sourceEnd;
  clip['timelineStartMs'] = timelineStart;
  clip['timelineEndMs'] = timelineEnd;
  clip['fitMode'] ??= 'fit';
  clip['origin'] ??= 'ai_generated';
  clip['muted'] ??= true;
  clip['volume'] = (clip['volume'] as num?)?.toDouble() ?? 0.0;
  _applyVisualOverrides(clip, spec);
  return clip;
}

extension Visuals on Integration {
  Json listVisualClips(EditorController e, int version) {
    final clips = [
      for (final c in visualClipsOf(e.edit)) _sanitizeVisualClip(c),
    ];
    final placedIds = {
      for (final c in clips)
        if (c['id'] is String) c['id'] as String,
    };
    final staged = [
      for (final c in (stagedVisualClips[e.id]?.values ?? const <Json>[]))
        {..._sanitizeVisualClip(c), 'placed': placedIds.contains(c['id'])},
    ];
    return {
      'projectId': e.id,
      'revision': version,
      'clips': clips,
      'staged': staged,
      'count': clips.length,
      'stagedCount': staged.length,
    };
  }

  Future<Json> handleVisual(
    EditorController e,
    String name,
    Json a,
    int version,
    int generation,
  ) async {
    switch (name) {
      case 'begin_visual_upload':
        await authorize({21}, name);
        final uploadId = await e.api.beginVisualUpload(
          e.id,
          a['mimeType'] as String,
          a['expectedBytes'] as int,
          a['label'] as String?,
        );
        if (generation != epoch || editor != e) {
          try {
            await e.api.abortVisualUpload(uploadId);
          } catch (_) {}
          invalid('Access changed during operation');
        }
        activeUploads[uploadId] = e.id;
        return {
          'projectId': e.id,
          'uploadId': uploadId,
          'mimeType': a['mimeType'],
          'expectedBytes': a['expectedBytes'],
          'maxChunkBytes': _maxVisualChunkBytes,
          'revision': version,
        };

      case 'append_visual_chunk':
        await authorize({21}, name);
        final uploadId = a['uploadId'] as String;
        if (activeUploads[uploadId] != e.id) {
          invalid('Unknown or unauthorized uploadId');
        }
        final chunk = _decodeStrictBase64(
          a['dataBase64'] as String,
          maxBytes: _maxVisualChunkBytes,
        );
        final written = await e.api.appendVisualChunk(
          uploadId,
          a['offset'] as int,
          chunk,
        );
        if (generation != epoch || editor != e) {
          invalid('Access changed during operation');
        }
        return {
          'projectId': e.id,
          'uploadId': uploadId,
          'offset': a['offset'],
          'chunkBytes': chunk.length,
          'bytesWritten': written,
          'revision': version,
        };

      case 'commit_visual_upload':
        await authorize({21}, name);
        final uploadId = a['uploadId'] as String;
        if (activeUploads[uploadId] != e.id) {
          invalid('Unknown or unauthorized uploadId');
        }
        final String raw;
        try {
          raw = await e.api.commitVisualUpload(
            uploadId,
            (a['origin'] as String?) ?? 'ai_generated',
            _normalizeOptionalText(a['prompt']),
            a['transcriptRef'] as String?,
          );
        } finally {
          activeUploads.remove(uploadId);
        }
        if (generation != epoch || editor != e) {
          invalid('Access changed during operation');
        }
        final clip = _parseAndVerifyCommittedClip(raw);
        final clipId = clip['id'] as String;
        stagedVisualClips.putIfAbsent(e.id, () => {})[clipId] = clip;
        return {
          'projectId': e.id,
          'clipId': clipId,
          'clip': _sanitizeVisualClip(clip),
          'revision': version,
        };

      case 'abort_visual_upload':
        await authorize({21}, name);
        final uploadId = a['uploadId'] as String;
        if (activeUploads[uploadId] != e.id) {
          invalid('Unknown or unauthorized uploadId');
        }
        try {
          await e.api.abortVisualUpload(uploadId);
        } finally {
          activeUploads.remove(uploadId);
        }
        return {
          'projectId': e.id,
          'uploadId': uploadId,
          'aborted': true,
          'revision': version,
        };

      case 'import_visual_clip':
        await authorize({21}, name);
        final bytes = _decodeStrictBase64(
          a['dataBase64'] as String,
          maxBytes: _maxInlineVisualBytes,
        );
        final uploadId = await e.api.beginVisualUpload(
          e.id,
          a['mimeType'] as String,
          bytes.length,
          a['label'] as String?,
        );
        if (generation != epoch || editor != e) {
          try {
            await e.api.abortVisualUpload(uploadId);
          } catch (_) {}
          invalid('Access changed during operation');
        }
        activeUploads[uploadId] = e.id;
        final String raw;
        try {
          await e.api.appendVisualChunk(uploadId, 0, bytes);
          if (generation != epoch || editor != e) {
            invalid('Access changed during operation');
          }
          raw = await e.api.commitVisualUpload(
            uploadId,
            (a['origin'] as String?) ?? 'ai_generated',
            _normalizeOptionalText(a['prompt']),
            a['transcriptRef'] as String?,
          );
        } catch (_) {
          try {
            await e.api.abortVisualUpload(uploadId);
          } catch (_) {}
          rethrow;
        } finally {
          activeUploads.remove(uploadId);
        }
        if (generation != epoch || editor != e) {
          invalid('Access changed during operation');
        }
        final clip = _parseAndVerifyCommittedClip(raw);
        final clipId = clip['id'] as String;
        stagedVisualClips.putIfAbsent(e.id, () => {})[clipId] = clip;
        return {
          'projectId': e.id,
          'clipId': clipId,
          'clip': _sanitizeVisualClip(clip),
          'bytes': bytes.length,
          'revision': version,
        };

      case 'get_sync_preview':
        return _syncPreview(e, a, version, generation);

      case 'place_visual_clip':
      case 'update_visual_clip':
      case 'remove_visual_clip':
      case 'propose_visual_plan':
        return _mutateVisualClips(e, name, a, version, generation);
    }
    invalid('Unknown visual tool');
  }

  Future<Json> _mutateVisualClips(
    EditorController e,
    String name,
    Json a,
    int version,
    int generation,
  ) async {
    if (e.blocked || e.operation?.state == 'running') {
      invalid('Restore preview or finish analysis first');
    }
    final bool preview = a['previewOnly'] ?? true;
    await authorize({2, if (!preview) 21}, name);
    if (a['revision'] != null && a['revision'] != version) {
      invalid('Stale revision');
    }
    final projectDuration = (e.project['duration'] as int?) ?? 0;
    final existing = visualClipsOf(e.edit);
    final staged = stagedVisualClips[e.id] ?? const <String, Json>{};
    final List<Json> nextClips;

    switch (name) {
      case 'place_visual_clip':
        final clipId = a['clipId'] as String;
        final base = staged[clipId];
        if (base == null) {
          invalid('Unknown or unstaged visual clip: $clipId');
        }
        nextClips = [...existing, _buildPlacedVisualClip(base, a)];

      case 'update_visual_clip':
        final clipId = a['clipId'] as String;
        nextClips = [for (final c in existing) clone(c)];
        final idx = nextClips.indexWhere((c) => c['id'] == clipId);
        if (idx < 0) {
          invalid('Visual clip not found: $clipId');
        }
        final target = nextClips[idx];
        for (final field in [
          'timelineStartMs',
          'timelineEndMs',
          'sourceStartMs',
          'sourceEndMs',
        ]) {
          if (a[field] != null) target[field] = a[field];
        }
        _applyVisualOverrides(target, a);

      case 'remove_visual_clip':
        final clipId = a['clipId'] as String;
        nextClips = [for (final c in existing) clone(c)];
        final beforeCount = nextClips.length;
        nextClips.removeWhere((c) => c['id'] == clipId);
        if (nextClips.length == beforeCount) {
          invalid('Visual clip not found: $clipId');
        }

      case 'propose_visual_plan':
        final bool replaceExisting = a['replaceExisting'] ?? false;
        final existingById = <String, Json>{
          for (final c in existing) c['id'] as String: c,
        };
        final placements = List<Json>.from(a['clips'] as List);
        final built = <Json>[];
        for (final item in placements) {
          final spec = Map<String, dynamic>.from(item);
          final clipId = spec['clipId'] as String;
          final base =
              staged[clipId] ?? (replaceExisting ? existingById[clipId] : null);
          if (base == null) {
            invalid('Unknown or unstaged visual clip: $clipId');
          }
          built.add(_buildPlacedVisualClip(base, spec));
        }
        nextClips = replaceExisting ? built : [...existing, ...built];

      default:
        invalid('Unknown visual mutation');
    }

    sortVisualClips(nextClips);
    final validationError = validateVisualClips(nextClips, projectDuration);
    if (validationError != null) invalid(validationError);

    final draft = clone(e.edit);
    if (nextClips.isEmpty) {
      draft.remove('visualClips');
    } else {
      draft['visualClips'] = nextClips;
    }

    if (generation != epoch ||
        editor != e ||
        version != e.revision ||
        e.blocked) {
      invalid('Stale project or permissions');
    }

    final previousPublic = [
      for (final c in existing) _sanitizeVisualClip(c),
    ];
    final proposedPublic = [
      for (final c in nextClips) _sanitizeVisualClip(c),
    ];

    if (preview) {
      final proposalId = uniqueId();
      if (e.drafts.length >= 12) e.drafts.remove(e.drafts.keys.first);
      e.drafts[proposalId] = {
        'edit': draft,
        'rights': [2, 21],
        'export': null,
      };
      return {
        'projectId': e.id,
        'proposalId': proposalId,
        'preview': true,
        'previousClips': previousPublic,
        'proposedClips': proposedPublic,
        'count': proposedPublic.length,
        'revision': version,
      };
    }

    if (e.selectedVisualClipId != null &&
        !nextClips.any((c) => c['id'] == e.selectedVisualClipId)) {
      e.selectedVisualClipId = null;
      if (e.selected == 'visualClip') e.selected = 'layout';
    }
    e.change((edit) {
      if (nextClips.isEmpty) {
        edit.remove('visualClips');
      } else {
        edit['visualClips'] = [for (final c in nextClips) clone(c)];
      }
    });
    return {
      'projectId': e.id,
      'preview': false,
      'previousClips': previousPublic,
      'proposedClips': proposedPublic,
      'count': proposedPublic.length,
      'revision': e.revision,
    };
  }

  Future<Json> _syncPreview(
    EditorController e,
    Json a,
    int version,
    int generation,
  ) async {
    final hasCamera = e.project['flattened'] != true;
    await authorize({6, if (hasCamera) 8}, 'get_sync_preview');
    final state = clone(e.edit);
    if (e.previewEdit != null) state['ranges'] = e.previewEdit!.retained;
    final timeline = Timeline(state['ranges']);
    final editedDuration = timeline.duration;
    if (editedDuration < 1) invalid('Empty timeline');

    final projectDuration = (e.project['duration'] as int?) ?? 0;
    final int paddingMs = (a['paddingMs'] as int?) ?? 250;
    final int maxWidth = (a['maximumWidth'] as int?) ?? 640;
    final allClips = visualClipsOf(state);
    final filterId = a['clipId'] as String?;
    final targetClips = filterId == null
        ? allClips
        : allClips.where((c) => c['id'] == filterId).toList();
    if (filterId != null && targetClips.isEmpty) {
      invalid('Visual clip not found: $filterId');
    }

    final samples = <Json>[];
    final seenEditedMs = <int>{};
    for (final clip in targetClips) {
      if (samples.length >= _maxSyncPreviewFrames) break;
      final start = clip['timelineStartMs'] as int;
      final end = clip['timelineEndMs'] as int;
      final mid = start + (end - start) ~/ 2;
      final maxSource = max(0, projectDuration - 1);
      final candidates = <(String, int)>[
        ('before', (start - paddingMs).clamp(0, maxSource)),
        ('midpoint', mid.clamp(0, maxSource)),
        ('after', (end + paddingMs).clamp(0, maxSource)),
      ];
      for (final (role, srcMs) in candidates) {
        if (samples.length >= _maxSyncPreviewFrames) break;
        final editedMs = timeline.editedAt(srcMs);
        if (editedMs == null || editedMs < 0 || editedMs >= editedDuration) {
          continue;
        }
        if (!seenEditedMs.add(editedMs)) continue;
        samples.add({
          'clipId': clip['id'],
          'role': role,
          'sourceMs': srcMs,
          'editedMs': editedMs,
        });
      }
    }

    if (samples.isEmpty) {
      return {
        'projectId': e.id,
        'revision': version,
        'paddingMs': paddingMs,
        'frames': const <Json>[],
        '_images': const <Json>[],
      };
    }

    final editedTimes = [for (final s in samples) s['editedMs'] as int];
    final maxHeight = (maxWidth * 9 ~/ 16).clamp(64, 1280);
    final rendered = await Inspection(e, state, {
      'source': 'composite',
      'timelineMode': 'edited',
      'maximumWidth': maxWidth,
      'maximumHeight': maxHeight,
    }).images(editedTimes);
    if (editor != e || generation != epoch || e.revision != version) {
      invalid('Stale inspection');
    }
    final rawFrames = List<Json>.from(rendered['frames'] as List);
    final frames = <Json>[
      for (final (i, frame) in rawFrames.indexed)
        {
          ...samples[i],
          ...frame,
        },
    ];
    return {
      'projectId': e.id,
      'revision': version,
      'paddingMs': paddingMs,
      'frames': frames,
      '_images': rendered['_images'],
    };
  }
}
