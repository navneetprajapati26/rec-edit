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
    final isV2 = e.isMultiClipProject;
    if (isV2) _addClipState(e, draft);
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
          // Clip projects keep their sound in assets.
          if (!e.hasAudioTrack) invalid('No sound on the timeline');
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
        final beforeCommandMs = editDuration(draft);
        if (op == 'restore_project_snapshot') {
          final saved = snapshot(e, args['snapshotId']);
          restoredExport = clone(saved["export"]);
          draft
            ..clear()
            ..addAll(clone(saved['edit']));
          if (isV2) {
            _addClipState(e, draft);
            // A snapshot may not unlock or restyle a track locked since.
            for (final t in e.tracks.where((t) => t['locked'] == true)) {
              final saved = (draft['tracks'] as List)
                  .cast<Json>()
                  .where((s) => _sameTrackId(s['id'], t['id']))
                  .firstOrNull;
              if (saved == null ||
                  jsonEncode(saved['frame']) != jsonEncode(t['frame'])) {
                invalid(_lockedTrackMessage(t));
              }
              saved['locked'] = true;
            }
          }
        } else if (op == 'set_background_image') {
          final key = await workspace.api.chooseBackground();
          if (key == null) invalid('Cancelled');
          draft['layout']['imageID'] = key;
        } else if (op == 'remove_silence') {
          final cuts = await _stillSilence(e, draft, c, () {
            if (generation != epoch || e.revision != version || editor != e) {
              invalid('Stale operation');
            }
          });
          if (cuts.isNotEmpty) {
            runEdit(
              draft,
              {
                'action': 'remove_ranges',
                'ranges': [
                  for (final r in cuts) {'start': r.first, 'end': r.last},
                ],
              },
              e.project['duration'],
              workspaceState.presets,
            );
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
          runEdit(draft, cmd, e.project['duration'], workspaceState.presets);
        }
        changes.add({
          'action': op,
          'beforeMs': beforeCommandMs,
          'afterMs': editDuration(draft),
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
    final draftClips = draft.containsKey('clips') ? clipsOf(draft) : e.clips;
    final draftTracks = draft.containsKey('tracks') ? tracksOf(draft) : e.tracks;
    if (isV2) {
      for (final t in e.tracks) {
        if (t['locked'] == true && trackById(draftTracks, t['id']) == null) {
          invalid(_lockedTrackMessage(t));
        }
      }
      final error =
          e.lockedTrackError(
            clipsIgnoringCanvasSize({...before, 'clips': e.clips}, draft),
          ) ??
          validateState(
            assets: draft.containsKey('assets') ? assetsOf(draft) : e.assets,
            tracks: draftTracks,
            clips: draftClips,
            groups: draft.containsKey('groups') ? groupsOf(draft) : e.groups,
          );
      if (error != null) invalid(error);
    }
    final beforeDurationMs = e.duration;
    final afterDurationMs = editDuration(draft);
    final visualError = validateVisualClips(
      visualClipsOf(draft),
      isV2 ? afterDurationMs : ((e.project['duration'] as int?) ?? 0),
    );
    if (visualError != null) invalid(visualError);
    final layoutOnlyOps = const {
      'update_layout',
      'set_background_image',
      'set_background_color',
      'align_webcam',
      'set_webcam_size',
      'set_webcam_shape',
      'reset_layout',
      'apply_layout_preset',
    };
    final isLayoutOnly = !applying &&
        (name == 'execute_edit_plan'
            ? List<Json>.from(args['commands'])
                .every((c) => layoutOnlyOps.contains(c['action']))
            : layoutOnlyOps.contains(name));
    // A multi-clip timeline may be empty: it can hold only tracks.
    if (!isLayoutOnly && !(isV2 && applying) && afterDurationMs < 1) {
      invalid('Empty timeline');
    }
    final key = uniqueId();
    final previousState = isV2 ? _addClipState(e, clone(before)) : before;
    final result = <String, dynamic>{
      'projectId': e.id,
      'revision': version,
      'preview': preview,
      if (args['detail'] == 'full') ...{'previous': before, 'proposed': draft},
      ..._changesBetween(previousState, draft),
      'beforeMs': beforeDurationMs,
      'afterMs': afterDurationMs,
      'warnings': [],
      'commands': changes,
      if (isV2)
        'trackChanges': _trackChanges(
          e.tracks,
          draftTracks,
          e.clips,
          draftClips,
        ),
    };
    if (args['includeImage'] == true && afterDurationMs > 0) {
      await authorize({6, if (!e.project['flattened']) 8}, name);
      final previewState = isV2
          ? {...draft, 'clips': draftClips, 'tracks': draftTracks}
          : draft;
      result.addAll(
        await Inspection(
          e,
          previewState,
          {},
        ).images([min(e.position, afterDurationMs - 1)]),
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
      if (!access.automatic) {
        await confirm(
          'Apply $name to ${e.project["name"]}?',
          '${timestamp(beforeDurationMs)} → ${timestamp(afterDurationMs)} · one undo step',
        );
      }
      if (generation != epoch || editor != e || version != e.revision) {
        invalid('Stale project or permissions');
      }
      if (draft.containsKey('tracks')) e.project['version'] = 3;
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

  /// Quiet parts of [draft] in edited time where the screen also stays still.
  Future<List<Span>> _stillSilence(
    EditorController e,
    Json draft,
    Json c,
    void Function() checkCurrent,
  ) async {
    final List<Span> spans;
    // Where a source range plays, in edited time.
    final List<Span> Function(int start, int end) played;
    String? assetId;
    if (playsClips(draft)) {
      final assets = assetsOf(draft);
      assetId = mainSoundAsset(
        soundClipsOf(tracksOf(draft), clipsOf(draft), assets),
        assets,
      );
      if (assetId == null) invalid('No sound on the timeline');
      final runs = assetRuns(draft, assetId);
      played = (start, end) => playedRanges(runs, start, end);
      spans = SilenceRemovalService.merge([
        for (final r in runs) [r.sourceStart, r.sourceEnd],
      ], runs.map((r) => r.sourceEnd).reduce(max));
    } else {
      final t = Timeline(draft['ranges']);
      spans = t.ranges;
      played = (start, end) {
        final from = t.editedAt(start);
        return [
          if (from != null) [from, from + end - start],
        ];
      };
    }
    final quiet = await e.api.analyzeAudio(
      AudioRequest(
        operation: uniqueId(),
        projectId: e.id,
        spans: [for (final r in spans) AudioSpan(start: r.first, end: r.last)],
        threshold: (c['threshold'] ?? -40) + 0.0,
        minimum: c['minimumDurationMs'] ?? 2000,
        before: 200,
        after: 250,
        pause: 300,
        adaptive: true,
        assetId: assetId,
      ),
    );
    final still = _watchedSource(draft);
    final cuts = <Span>[];
    for (final q in quiet) {
      for (final part in played(q.start, q.end)) {
        checkCurrent();
        final length = part.last - part.first;
        if (length < 100) continue;
        final stats = await Inspection(e, draft, {
          'source': still,
          'startMs': part.first,
          'endMs': part.last,
          'maximumFrames': min(40, max(3, length ~/ 350)),
          'threshold': c['staticThreshold'] ?? .002,
        }).activity();
        if ((stats['samples'] as List).any((row) => row['static'] != true)) {
          continue;
        }
        cuts.addAll([
          for (final cut in played(q.cutStart, q.cutEnd))
            if (cut.first >= part.first && cut.last <= part.last) cut,
        ]);
      }
    }
    return cuts;
  }

  List<Json> snapshotsFor(EditorController e) =>
      List<Json>.from(workspaceState.prefs['snapshots-${e.id}'] ?? []);
  Json snapshot(EditorController e, String id) {
    final item = clone(
      snapshotsFor(e).where((x) => x['id'] == id).firstOrNull ??
          invalid('Unknown snapshot'),
    );
    final edit = item['edit'];
    // Snapshots saved before tracks existed.
    if (edit is Json &&
        edit['clips'] is List &&
        edit['layout'] is Map &&
        !edit.containsKey('tracks')) {
      final clips = clipsOf(edit);
      edit['tracks'] = migrateClipsToTracks(
        projectId: e.id,
        clips: clips,
        layout: edit['layout'] as Json,
      );
      edit['clips'] = clips;
    }
    return item;
  }
}

/// A project with clips draws from these too, wherever they are stored.
Json _addClipState(EditorController e, Json state) => state
  ..['assets'] ??= copyItems(e.assets)
  ..['tracks'] ??= copyItems(e.tracks)
  ..['clips'] ??= copyItems(e.clips)
  ..['groups'] ??= copyItems(e.groups);

/// The edit as the editor shows it, with a previewed proposal applied.
Json _shownEdit(EditorController e) {
  final state = clone(e.shownEdit);
  return e.isMultiClipProject ? _addClipState(e, state) : state;
}

/// The picture that must stay still for a pause to count as silence. Without a
/// screen or video clip, that is the finished picture.
String _watchedSource(Json state) =>
    !playsClips(state) ||
        clipsOf(
          state,
        ).any((c) => c['sourceRole'] == 'screen' || c['sourceRole'] == 'video')
    ? 'screen'
    : 'composite';

/// The asset that is mainly heard in a project with clips.
String? _mainSound(EditorController e) =>
    mainSoundAsset(e.activeAudioClips, e.assets);

/// What [_mainSound] plays between two times on the timeline, in source time.
List<Span> _soundSource(EditorController e, int start, int end) => [
  if (_mainSound(e) case final asset?)
    for (final r in sourceRunsOf(
      e.activeAudioClips.where((c) => isClipOf(c, asset)),
      from: start,
      to: end,
    ))
      [r.sourceStart, r.sourceEnd],
];

/// Longer lists of changes are cut here and their full length is returned too.
const _maxListedChanges = 50;

Json _bounded(String name, List<dynamic> items) => {
  name: items.take(_maxListedChanges).toList(),
  if (items.length > _maxListedChanges) '${name}Count': items.length,
};

/// The fields of [after] that differ from [before]. A removed field is null.
Json _changedFields(Json before, Json after) => {
  for (final key in {...before.keys, ...after.keys})
    if (jsonEncode(before[key]) != jsonEncode(after[key])) key: after[key],
};

/// What differs between two edit states: `changed`, and the ids of new items.
/// Lists give created items in full, changed fields of the others, and the ids
/// of removed ones.
Json _changesBetween(Json before, Json after) {
  final changed = <String, dynamic>{};
  final createdIds = <String>[];
  Json track(Json t, List<Json> all) =>
      _publicTrack(t, all, const [])..remove('clipCount');
  final lists = <String, Json Function(Json, List<Json>)>{
    'tracks': track,
    'clips': (c, _) => _sanitizeTimelineClip(c),
    'groups': (g, _) => _sanitizeClipGroup(g),
    'assets': (a, _) => _sanitizeProjectAsset(a),
    'visualClips': (c, _) => _sanitizeVisualClip(c),
    'markers': (m, _) => m,
    'assetFolders': (f, _) => f,
  };
  List<Json> items(Json state, String name) => [
    for (final item in state[name] as List? ?? const [])
      if (item is Map) Map<String, dynamic>.from(item),
  ];
  for (final MapEntry(key: name, value: public) in lists.entries) {
    if (!before.containsKey(name) && !after.containsKey(name)) continue;
    final old = items(before, name), next = items(after, name);
    String id(Json item) => '${item['id']}'.toLowerCase();
    final oldById = {for (final x in old) id(x): x};
    final nextIds = {for (final x in next) id(x)};
    final created = [
      for (final x in next)
        if (!oldById.containsKey(id(x))) public(x, next),
    ];
    final updated = [
      for (final x in next)
        if (oldById[id(x)] case final was?)
          if (_changedFields(public(was, old), public(x, next))
              case final fields when fields.isNotEmpty)
            {'id': x['id'], ...fields},
    ];
    final removed = [
      for (final x in old)
        if (!nextIds.contains(id(x))) x['id'],
    ];
    if (created.isEmpty && updated.isEmpty && removed.isEmpty) continue;
    createdIds.addAll([for (final x in created) '${x['id']}']);
    changed[name] = {
      if (created.isNotEmpty) ..._bounded('created', created),
      if (updated.isNotEmpty) ..._bounded('updated', updated),
      if (removed.isNotEmpty) ..._bounded('removed', removed),
    };
  }
  if (_changedFields(
        before['layout'] as Json? ?? const {},
        after['layout'] as Json? ?? const {},
      )
      case final fields when fields.isNotEmpty) {
    changed['layout'] = {
      for (final MapEntry(:key, :value) in fields.entries)
        key: value is Json && before['layout']?[key] is Json
            ? _changedFields(before['layout'][key], value)
            : value,
    };
  }
  for (final MapEntry(:key, :value) in _changedFields(before, after).entries) {
    if (key == 'layout' || lists.containsKey(key)) continue;
    if (value is List) {
      changed.addAll(_bounded(key, value));
    } else {
      changed[key] = value;
    }
  }
  return {'changed': changed, ..._bounded('createdIds', createdIds)};
}

bool _sameTrackId(Object? a, Object? b) =>
    a is String && b is String && a.toLowerCase() == b.toLowerCase();

String _lockedTrackMessage(Json track) => 'Track "${track['name']}" is locked.';

const _trackPublicFields = [
  'id',
  'kind',
  'name',
  'suggestedRole',
  'color',
  'locked',
  'hidden',
  'muted',
  'solo',
  'syncLock',
  'height',
  'frame',
];

Json _publicTrack(Json track, List<Json> tracks, List<Json> clips) => {
  for (final key in _trackPublicFields) key: track[key],
  'index': tracks.indexWhere((t) => _sameTrackId(t['id'], track['id'])),
  'clipCount': clips
      .where((c) => _sameTrackId(c['trackId'], track['id']))
      .length,
};

/// Tracks as clients see them, top to bottom. Index 0 is the front.
List<Json> _publicTracks(List<Json> tracks, List<Json> clips) => [
  for (final t in tracks) _publicTrack(t, tracks, clips),
];

Json _publicSlot(Json slot) => {
  for (final key in ['name', 'kind', 'suggestedRole', 'frame']) key: slot[key],
};

Json _trackChanges(
  List<Json> before,
  List<Json> after,
  List<Json> beforeClips,
  List<Json> afterClips,
) {
  final kept = [
    for (final t in after)
      if (trackById(before, t['id']) case final old?) (old, t),
  ];
  final oldFrames = {
    for (final c in beforeClips)
      if (c['layerOverride'] != null) c['id'],
  };
  final beforeOrder = [
    for (final t in before)
      if (trackById(after, t['id']) != null) (t['id'] as String).toLowerCase(),
  ];
  return {
    'added': [
      for (final t in after)
        if (trackById(before, t['id']) == null)
          _publicTrack(t, after, afterClips),
    ],
    'removed': [
      for (final t in before)
        if (trackById(after, t['id']) == null)
          {'id': t['id'], 'name': t['name']},
    ],
    'changed': [
      for (final (old, t) in kept)
        if ([
              for (final key in _trackPublicFields)
                if (jsonEncode(old[key]) != jsonEncode(t[key])) key,
            ]
            case final fields when fields.isNotEmpty)
          {'id': t['id'], 'name': t['name'], 'fields': fields},
    ],
    'reordered':
        beforeOrder.join() !=
        [for (final (_, t) in kept) (t['id'] as String).toLowerCase()].join(),
    'clipFramesReset': afterClips
        .where((c) => c['layerOverride'] == null && oldFrames.contains(c['id']))
        .length,
  };
}

/// The track a client asked for, or null when it left the choice to the app.
/// `track` is the old name-based input, kept for one release.
Json? _requestedTrack(Json a, List<Json> tracks) {
  final id = a['trackId'] as String?;
  final name = (a['track'] as String?)?.trim();
  final byId = trackById(tracks, id);
  if (id != null && byId == null) {
    invalid('Track not found: $id. ${_availableTracks(tracks)}');
  }
  if (name == null) return byId;
  final key = name.toLowerCase();
  var matches = [
    for (final t in tracks)
      if ((t['name'] as String).toLowerCase() == key) t,
  ];
  if (matches.isEmpty) {
    final role = key == 'main' || key == 'overlay' ? 'video' : key;
    matches = [
      for (final t in tracks)
        if (t['suggestedRole'] == role) t,
    ];
  }
  if (byId != null) {
    if (matches.any((t) => t['id'] == byId['id'])) return byId;
    invalid('trackId and track name different tracks. Pass only trackId.');
  }
  if (matches.length == 1) return matches.single;
  invalid(
    '${matches.isEmpty ? 'No track matches' : 'More than one track matches'} '
    '"$name". Pass trackId. ${_availableTracks(tracks)}',
  );
}

String _availableTracks(List<Json> tracks) => tracks.isEmpty
    ? 'The project has no tracks yet: use add_track.'
    : 'Available tracks: ${[
        for (final t in tracks) '"${t['name']}" (${t['kind']}, ${t['id']})',
      ].join(', ')}.';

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

  Future<void> _authorizeEither(int primary, int alternate, String name) async {
    if (access.allowed.contains(primary) ||
        granted.contains(primary) ||
        access.allowed.contains(alternate) ||
        granted.contains(alternate)) {
      return;
    }
    if (access.ask.contains(primary)) {
      return authorize({primary}, name);
    }
    if (access.ask.contains(alternate)) {
      return authorize({alternate}, name);
    }
    invalid('Permission denied. ${rights[primary]}');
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
        await _authorizeEither(21, 22, name);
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
        await _authorizeEither(21, 22, name);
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
        await _authorizeEither(21, 22, name);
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
    _requireEditable(e);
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

    final summary = <String, dynamic>{
      if (a['detail'] == 'full') ...{
        'previousClips': [for (final c in existing) _sanitizeVisualClip(c)],
        'proposedClips': [for (final c in nextClips) _sanitizeVisualClip(c)],
      },
      ..._changesBetween(e.edit, draft),
      'beforeMs': e.duration,
      'afterMs': e.duration,
      'count': nextClips.length,
    };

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
        ...summary,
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
      ...summary,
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
    final state = _shownEdit(e);
    final isV2 = e.isMultiClipProject;
    final timeline = isV2 ? e.editedTimeline : Timeline(state['ranges']);
    final editedDuration = editDuration(state);
    if (editedDuration < 1) invalid('Empty timeline');

    final projectDuration = isV2
        ? editedDuration
        : ((e.project['duration'] as int?) ?? 0);
    final int paddingMs = (a['paddingMs'] as int?) ?? 250;
    final int maxWidth = (a['maximumWidth'] as int?) ?? 640;
    final allClips = isV2
        ? [
            for (final c in clipsOf(state))
              if (c['sourceRole'] == 'video' || c['sourceRole'] == 'screen') c,
          ]
        : visualClipsOf(state);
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
        final editedMs = isV2 ? srcMs : timeline.editedAt(srcMs);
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

// ============================================================================
// Phase 10: Schema v2 Multi-Clip Projects, Asset Pool & Clip Group MCP Tools
// ============================================================================

const _assetPublicFields = {
  'id',
  'kind',
  'label',
  'relativeMediaPath',
  'mediaDurationMs',
  'width',
  'height',
  'fps',
  'audioRate',
  'channels',
  'tracks',
  'createdAt',
  'origin',
  'folderId',
  'metadata',
};

const _assetMetadataPublicFields = {
  'prompt',
  'scriptBeatRef',
  'transcriptRef',
  'captureMode',
  'initialLayout',
};

const _clipPublicFields = {
  'id',
  'assetId',
  'trackId',
  'sourceRole',
  'sourceStartMs',
  'sourceEndMs',
  'timelineStartMs',
  'timelineEndMs',
  'label',
  'groupId',
  'muted',
  'volume',
  'fitMode',
  'layerOverride',
  'placeholder',
};

const _groupPublicFields = {
  'id',
  'name',
  'clipIds',
  'color',
  'createdAt',
};

final _v2GroupColorPattern = RegExp(r'^#?[0-9a-fA-F]{6}([0-9a-fA-F]{2})?$');

Json _sanitizeProjectAsset(Json raw, {int? usedCount}) {
  final out = <String, dynamic>{};
  for (final key in _assetPublicFields) {
    if (!raw.containsKey(key)) continue;
    final value = raw[key];
    if (key == 'relativeMediaPath') {
      if (value == null) {
        out[key] = null;
      } else if (value is String && isValidAssetRelativePath(value)) {
        out[key] = value;
      } else {
        throw const FormatException('Invalid asset relativeMediaPath');
      }
    } else if (key == 'metadata' && value is Map) {
      final meta = <String, dynamic>{};
      for (final mKey in _assetMetadataPublicFields) {
        if (value.containsKey(mKey) && value[mKey] != null) {
          meta[mKey] = value[mKey];
        }
      }
      if (meta.isNotEmpty) out[key] = meta;
    } else if (key == 'tracks' && value is Map) {
      final tracks = <String, dynamic>{};
      for (final entry in value.entries) {
        if (!validAssetTrackRoles.contains(entry.key)) continue;
        final info = entry.value;
        if (info is Map) {
          tracks[entry.key as String] = {
            if (info.containsKey('trackID')) 'trackID': info['trackID'],
            if (info.containsKey('offsetSec')) 'offsetSec': info['offsetSec'],
          };
        }
      }
      out[key] = tracks;
    } else {
      out[key] = value;
    }
  }
  if (usedCount != null) out['usedCount'] = usedCount;
  return out;
}

Json _sanitizeTimelineClip(Json raw) {
  final out = <String, dynamic>{};
  for (final key in _clipPublicFields) {
    if (raw.containsKey(key)) {
      out[key] = raw[key];
    }
  }
  return out;
}

Json _sanitizeClipGroup(Json raw) {
  final out = <String, dynamic>{};
  for (final key in _groupPublicFields) {
    if (raw.containsKey(key)) {
      out[key] = key == 'clipIds' && raw[key] is List
          ? List<String>.from(raw[key] as List)
          : raw[key];
    }
  }
  return out;
}

Json _parseAndVerifyProjectAsset(String rawJson, {bool allowPlaceholder = true}) {
  final dynamic decoded;
  try {
    decoded = jsonDecode(rawJson);
  } on FormatException {
    throw const FormatException('Invalid project asset metadata');
  }
  if (decoded is! Map) {
    throw const FormatException('Invalid project asset metadata');
  }
  final asset = _sanitizeProjectAsset(Map<String, dynamic>.from(decoded));
  final id = asset['id'];
  final kind = asset['kind'];
  final path = asset['relativeMediaPath'];
  final mediaDuration = asset['mediaDurationMs'];
  if (id is! String || id.isEmpty) {
    throw const FormatException('Project asset missing id');
  }
  if (kind is! String || !validAssetKinds.contains(kind)) {
    throw const FormatException('Invalid project asset kind');
  }
  if (kind == 'ai_placeholder') {
    if (!allowPlaceholder) {
      throw const FormatException('Unexpected placeholder asset');
    }
    if (path != null) {
      throw const FormatException(
        'Placeholder asset must have null relativeMediaPath',
      );
    }
  } else {
    if (path is! String || !isValidAssetRelativePath(path)) {
      throw const FormatException('Invalid project asset relativeMediaPath');
    }
  }
  if (mediaDuration is! int || mediaDuration <= 0) {
    throw const FormatException('Project asset has invalid duration');
  }
  return asset;
}

List<Json> _sortClipsByTimeline(List<Json> clips) {
  final out = [for (final c in clips) clone(c)];
  out.sort((a, b) {
    final startCmp = ((a['timelineStartMs'] as int?) ?? 0).compareTo(
      (b['timelineStartMs'] as int?) ?? 0,
    );
    if (startCmp != 0) return startCmp;
    final trackCmp = ((a['trackId'] as String?) ?? '').compareTo(
      (b['trackId'] as String?) ?? '',
    );
    if (trackCmp != 0) return trackCmp;
    return ((a['id'] as String?) ?? '').compareTo((b['id'] as String?) ?? '');
  });
  return out;
}

/// Which stream of [asset] a new clip reads: the requested one, else the one
/// that suits the requested track, else the asset's main picture.
String _roleForClip(
  Json asset,
  String? requestedRole,
  Json? track,
  List<Json> clips,
) {
  final roles = clipRolesOf(asset);
  final forCamera =
      track != null &&
      (track['suggestedRole'] == 'camera' ||
          clips.any(
            (c) =>
                _sameTrackId(c['trackId'], track['id']) &&
                c['sourceRole'] == 'camera',
          ));
  final role =
      requestedRole ??
      (track?['kind'] == 'audio'
          ? 'audio'
          : roles.contains('camera') && forCamera
          ? 'camera'
          : roles.first);
  if (!roles.contains(role)) {
    invalid(
      role == 'audio' && requestedRole == null
          ? 'Track "${track!['name']}" is an audio track and asset '
                '"${asset['label']}" has no audio.'
          : 'Asset "${asset['label']}" has no $role stream. '
                'Available: ${roles.join(', ')}.',
    );
  }
  if (track != null && (role == 'audio') != (track['kind'] == 'audio')) {
    invalid(
      'Track "${track['name']}" is ${track['kind'] == 'audio' ? 'an audio' : 'a video'} '
      'track and cannot hold ${role == 'audio' ? 'an audio' : 'a $role'} clip.',
    );
  }
  return role;
}

/// Whether a new clip is heard. Footage laid over other clips starts silent, and
/// a recorded picture leaves the sound to its own audio clip.
bool _carriesAudio(Json asset, String role, {required bool overOthers}) =>
    switch (role) {
      'audio' => true,
      'video' =>
        asset['kind'] != 'image' &&
            asset['kind'] != 'ai_placeholder' &&
            (asset['kind'] == 'flattened_legacy' || !overOthers),
      _ => false,
    };

bool _coversCanvas(Json? frame, Json layout) =>
    frame == null ||
    (frame['x'] as num) <= 0 &&
        (frame['y'] as num) <= 0 &&
        (frame['width'] as num) >= (layout['width'] as num) &&
        (frame['height'] as num) >= (layout['height'] as num);

void _pruneEditorSelectionV2(EditorController e) {
  final validClipIds = {for (final c in e.clips) c['id'] as String};
  e.selectedClipIds.removeWhere((cid) => !validClipIds.contains(cid));
  if (e.selectedGroupId != null && e.groupById(e.selectedGroupId!) == null) {
    e.selectedGroupId = null;
  }
  if (e.selectedClipIds.isEmpty && e.selectedGroupId == null) {
    if (e.selected == 'clip' || e.selected == 'group') {
      e.selected = 'layout';
    }
  } else if (e.selectedGroupId == null && e.selected == 'group') {
    e.selected = e.selectedClipIds.isNotEmpty ? 'clip' : 'layout';
  }
}

void _upsertAssetInEditor(EditorController e, Json asset) {
  final key = (asset['id'] as String).toLowerCase();
  final nextAssets = copyItems(e.assets);
  final idx = nextAssets.indexWhere(
    (a) => (a['id'] as String?)?.toLowerCase() == key,
  );
  if (idx >= 0) {
    nextAssets[idx] = clone(asset);
  } else {
    nextAssets.add(clone(asset));
  }
  e.project['version'] = 3;
  e.project['assets'] = [for (final a in nextAssets) clone(a)];
  if (!e.project.containsKey('tracks')) e.project['tracks'] = e.tracks;
  if (!e.project.containsKey('clips')) e.project['clips'] = e.clips;
  if (!e.project.containsKey('groups')) e.project['groups'] = e.groups;
  e.syncV2FromProject();
  for (final stack in [e.history.undoStack, e.history.redoStack]) {
    for (final snap in stack) {
      if (!snap.containsKey('assets')) continue;
      final list = assetsOf(snap);
      final pos = list.indexWhere(
        (a) => (a['id'] as String?)?.toLowerCase() == key,
      );
      if (pos >= 0) {
        list[pos] = clone(asset);
      } else {
        list.add(clone(asset));
      }
      snap['assets'] = list;
    }
  }
}

extension ProjectV2Tools on Integration {
  Json readProjectV2(EditorController e, String name, Json a, int version) {
    final assets = e.assets;
    final clips = e.clips;
    final groups = e.groups;
    switch (name) {
      case 'list_project_assets':
        final sanitized = [
          for (final asset in assets)
            _sanitizeProjectAsset(
              asset,
              usedCount: clipUsedCount(clips, asset['id'] as String? ?? ''),
            ),
        ];
        return {
          'projectId': e.id,
          'revision': version,
          'assets': sanitized,
          'count': sanitized.length,
        };

      case 'list_timeline_clips':
        final track = _requestedTrack(a, e.tracks);
        final filtered = track == null
            ? clips
            : clips
                  .where((c) => _sameTrackId(c['trackId'], track['id']))
                  .toList();
        final ordered = _sortClipsByTimeline(filtered);
        return {
          'projectId': e.id,
          'revision': version,
          'clips': [for (final c in ordered) _sanitizeTimelineClip(c)],
          'count': ordered.length,
          'tracks': _publicTracks(e.tracks, clips),
          'timelineDurationMs': timelineDurationOf(clips),
        };

      case 'list_tracks':
        return {
          'projectId': e.id,
          'revision': version,
          'tracks': _publicTracks(e.tracks, clips),
          'count': e.tracks.length,
        };

      case 'list_clip_groups':
        final sanitized = [
          for (final g in groups) _sanitizeClipGroup(g),
        ];
        return {
          'projectId': e.id,
          'revision': version,
          'groups': sanitized,
          'count': sanitized.length,
        };

      case 'get_clip_details':
        final clipId = a['clipId'] as String;
        final key = clipId.toLowerCase();
        final clip = clips
            .where((c) => (c['id'] as String?)?.toLowerCase() == key)
            .firstOrNull;
        if (clip == null) invalid('Clip not found: $clipId');
        final assetId = (clip['assetId'] as String?)?.toLowerCase() ?? '';
        final rawAsset = assets
            .where((x) => (x['id'] as String?)?.toLowerCase() == assetId)
            .firstOrNull;
        final groupId = (clip['groupId'] as String?)?.toLowerCase();
        final rawGroup = groupId == null
            ? null
            : groups
                  .where((g) => (g['id'] as String?)?.toLowerCase() == groupId)
                  .firstOrNull;
        final track = trackById(e.tracks, clip['trackId']);
        final sameTrack = _sortClipsByTimeline(
          clips
              .where((c) => _sameTrackId(c['trackId'], clip['trackId']))
              .toList(),
        );
        final pos = sameTrack.indexWhere(
          (c) => (c['id'] as String?)?.toLowerCase() == key,
        );
        final prev = pos > 0 ? _sanitizeTimelineClip(sameTrack[pos - 1]) : null;
        final next = pos >= 0 && pos < sameTrack.length - 1
            ? _sanitizeTimelineClip(sameTrack[pos + 1])
            : null;
        return {
          'projectId': e.id,
          'revision': version,
          'clip': _sanitizeTimelineClip(clip),
          if (track != null) 'track': _publicTrack(track, e.tracks, clips),
          'asset': rawAsset == null
              ? null
              : _sanitizeProjectAsset(
                  rawAsset,
                  usedCount: clipUsedCount(clips, rawAsset['id'] as String),
                ),
          'group': rawGroup == null ? null : _sanitizeClipGroup(rawGroup),
          'neighbors': {'previous': prev, 'next': next},
        };

      case 'validate_timeline':
        return _validateTimeline(e, version);

      case 'list_asset_folders':
        final rawFolders = _foldersOf(e);
        final foldersOut = <Json>[];
        for (final f in rawFolders) {
          final fid = (f['id'] as String? ?? '').toLowerCase();
          final itemCount = assets
              .where(
                (x) =>
                    x['folderId'] is String &&
                    (x['folderId'] as String).toLowerCase() == fid,
              )
              .length;
          final subfolderCount = rawFolders
              .where(
                (x) =>
                    x['parentId'] is String &&
                    (x['parentId'] as String).toLowerCase() == fid,
              )
              .length;
          foldersOut.add({
            'id': f['id'],
            'name': f['name'],
            'parentId': f['parentId'],
            'createdAt': f['createdAt'],
            'itemCount': itemCount,
            'subfolderCount': subfolderCount,
          });
        }
        final rootAssetCount = assets.where((x) => x['folderId'] == null).length;
        return {
          'projectId': e.id,
          'revision': version,
          'folders': foldersOut,
          'count': foldersOut.length,
          'rootAssetCount': rootAssetCount,
        };
    }
    invalid('Unknown Schema v2 read tool');
  }

  List<Json> _foldersOf(EditorController e) => e.edit.containsKey('assetFolders')
      ? assetFoldersOf(e.edit)
      : assetFoldersOf(e.project);

  Json _validateTimeline(EditorController e, int version) {
    final isV2 = e.isMultiClipProject;
    final allAssets = e.assets;
    final allClips = e.clips;
    final allGroups = e.groups;
    final allTracks = e.tracks;
    final canvasW = e.canvasWidth;
    final canvasH = e.canvasHeight;
    final canvasRatio = canvasW / max(1, canvasH);
    final totalMs = e.duration;
    final issues = <Json>[];

    void addIssue(
      String kind,
      String severity,
      String message, {
      String? clipId,
      String? assetId,
      String? groupId,
      String? trackId,
      int? startMs,
      int? endMs,
      String? suggestion,
    }) {
      issues.add({
        'kind': kind,
        'severity': severity,
        'message': message,
        'clipId': ?clipId,
        'assetId': ?assetId,
        'groupId': ?groupId,
        'trackId': ?trackId,
        'startMs': ?startMs,
        'endMs': ?endMs,
        'suggestion': ?suggestion,
      });
    }

    if (totalMs <= 0) {
      addIssue(
        'empty_timeline',
        'warning',
        'The timeline has no media duration.',
        suggestion: 'Import or record media and add clips to the timeline.',
      );
    }

    if (!isV2) {
      return {
        'projectId': e.id,
        'schemaVersion': e.project['version'] ?? 1,
        'revision': version,
        'valid': issues.every((i) => i['severity'] != 'error'),
        'timelineDurationMs': totalMs,
        'issues': issues,
        'summary': {'errorCount': 0, 'warningCount': issues.length},
      };
    }

    final assetById = <String, Json>{
      for (final a in allAssets)
        if (a['id'] is String) (a['id'] as String).toLowerCase(): a,
    };
    final clipById = <String, Json>{
      for (final c in allClips)
        if (c['id'] is String) (c['id'] as String).toLowerCase(): c,
    };

    // 1. Timeline coverage gaps across all clips.
    if (allClips.isNotEmpty && totalMs > 0) {
      final merged = SilenceRemovalService.merge([
        for (final c in allClips)
          [c['timelineStartMs'] as int, c['timelineEndMs'] as int],
      ], totalMs);
      var cursor = 0;
      for (final r in merged) {
        if (cursor < r.first) {
          addIssue(
            'timeline_gap',
            'warning',
            'Empty timeline gap from $cursor ms to ${r.first} ms.',
            startMs: cursor,
            endMs: r.first,
            suggestion: 'Shift subsequent clips earlier or fill with a visual clip.',
          );
        }
        cursor = r.last;
      }
      if (cursor < totalMs) {
        addIssue(
          'timeline_gap',
          'warning',
          'Trailing gap from $cursor ms to $totalMs ms.',
          startMs: cursor,
          endMs: totalMs,
          suggestion: 'Extend or trim clips to close the trailing gap.',
        );
      }
    }

    // 2. Per-clip asset, placeholder, source range, visibility, and aspect ratio checks.
    final byTrack = <String, List<Json>>{};
    for (final c in allClips) {
      final cid = c['id'] as String? ?? '';
      final trackId = c['trackId'] as String? ?? '';
      byTrack.putIfAbsent(trackId.toLowerCase(), () => []).add(c);
      if (trackById(allTracks, trackId) == null) {
        addIssue(
          'missing_track',
          'error',
          'Clip "${c['label']}" references a missing track.',
          clipId: cid,
          trackId: trackId,
          suggestion: 'Move the clip to a track from list_tracks with move_clip.',
        );
      }
      final assetId = c['assetId'] as String? ?? '';
      final asset = assetById[assetId.toLowerCase()];
      if (asset == null) {
        addIssue(
          'missing_asset',
          'error',
          'Clip references missing asset $assetId.',
          clipId: cid,
          assetId: assetId,
          suggestion: 'Replace the clip asset or remove the broken clip.',
        );
        continue;
      }
      if (c['placeholder'] == true || asset['kind'] == 'ai_placeholder') {
        addIssue(
          'unresolved_placeholder',
          'warning',
          'Clip "${c['label']}" is an unresolved AI placeholder.',
          clipId: cid,
          assetId: assetId,
          startMs: c['timelineStartMs'] as int?,
          endMs: c['timelineEndMs'] as int?,
          suggestion: 'Upload a generated clip and pass replaceClipId to commit_asset_upload.',
        );
      }
      final ss = (c['sourceStartMs'] as int?) ?? 0;
      final se = (c['sourceEndMs'] as int?) ?? 0;
      final mediaDur = (asset['mediaDurationMs'] as int?) ?? 0;
      if (ss < 0 || se <= ss || (mediaDur > 0 && se > mediaDur)) {
        addIssue(
          'invalid_source_range',
          'error',
          'Clip "${c['label']}" source range [$ss, $se) exceeds asset duration $mediaDur ms.',
          clipId: cid,
          assetId: assetId,
          suggestion: 'Adjust sourceStartMs/sourceEndMs with update_clip.',
        );
      }
      final lo = c['layerOverride'];
      if (lo is Map) {
        if (lo['visible'] == false) {
          addIssue(
            'invisible_layer',
            'warning',
            'Clip "${c['label']}" has layerOverride.visible set to false.',
            clipId: cid,
            suggestion: 'Set visible to true if the clip should be rendered.',
          );
        }
        final lx = (lo['x'] as num?)?.toDouble() ?? 0;
        final ly = (lo['y'] as num?)?.toDouble() ?? 0;
        final lw = (lo['width'] as num?)?.toDouble() ?? 0;
        final lh = (lo['height'] as num?)?.toDouble() ?? 0;
        if (lx + lw > canvasW + 1 || ly + lh > canvasH + 1) {
          addIssue(
            'off_canvas_layer',
            'warning',
            'Clip "${c['label']}" extends beyond canvas (${canvasW}x$canvasH).',
            clipId: cid,
            suggestion: 'Update layerOverride coordinates to fit inside the canvas.',
          );
        }
      }
      final aw = (asset['width'] as num?)?.toDouble() ?? 0;
      final ah = (asset['height'] as num?)?.toDouble() ?? 0;
      if (!isAudioClip(c) && aw > 0 && ah > 0) {
        final assetRatio = aw / ah;
        final ratioDiff = (assetRatio - canvasRatio).abs() / max(canvasRatio, 0.01);
        if (ratioDiff > 0.35 && c['fitMode'] != 'fit') {
          addIssue(
            'aspect_ratio_mismatch',
            'info',
            'Clip "${c['label']}" (${aw.round()}x${ah.round()}) differs from canvas aspect ratio (${canvasW}x$canvasH).',
            clipId: cid,
            assetId: assetId,
            suggestion: 'Consider setting fitMode to "fit" or updating the clip layerOverride.',
          );
        }
      }
    }

    // 3. Same-track overlap detection.
    for (final entry in byTrack.entries) {
      final ordered = _sortClipsByTimeline(entry.value);
      for (var i = 1; i < ordered.length; i++) {
        final prev = ordered[i - 1];
        final curr = ordered[i];
        final prevEnd = prev['timelineEndMs'] as int;
        final currStart = curr['timelineStartMs'] as int;
        if (prevEnd > currStart) {
          addIssue(
            'overlapping_clips',
            'error',
            'Clips overlap on track "${trackById(allTracks, entry.key)?['name'] ?? entry.key}" between $currStart ms and $prevEnd ms.',
            clipId: curr['id'] as String?,
            trackId: curr['trackId'] as String?,
            startMs: currStart,
            endMs: prevEnd,
            suggestion: 'Move or trim one of the overlapping clips.',
          );
        }
      }
    }

    // 4. Audio coverage gaps.
    final audioClips = e.activeAudioClips;
    if (totalMs > 0 && audioClips.isNotEmpty) {
      final mergedAudio = SilenceRemovalService.merge([
        for (final c in audioClips)
          [c['timelineStartMs'] as int, c['timelineEndMs'] as int],
      ], totalMs);
      var cursor = 0;
      for (final r in mergedAudio) {
        if (cursor < r.first) {
          addIssue(
            'audio_gap',
            'warning',
            'No unmuted audio between $cursor ms and ${r.first} ms.',
            startMs: cursor,
            endMs: r.first,
            suggestion: 'Verify this silence is intentional or extend the audio clip.',
          );
        }
        cursor = r.last;
      }
      if (cursor < totalMs) {
        addIssue(
          'audio_gap',
          'warning',
          'No unmuted audio between $cursor ms and $totalMs ms.',
          startMs: cursor,
          endMs: totalMs,
          suggestion: 'Verify this trailing silence is intentional.',
        );
      }
    }

    // 5. Broken clip groups.
    for (final g in allGroups) {
      final gid = g['id'] as String? ?? '';
      final memberIds = List<String>.from(g['clipIds'] as List? ?? const []);
      for (final mid in memberIds) {
        if (!clipById.containsKey(mid.toLowerCase())) {
          addIssue(
            'broken_group',
            'error',
            'Group "${g['name']}" references missing clip $mid.',
            groupId: gid,
            clipId: mid,
            suggestion: 'Ungroup or remove the stale clip reference.',
          );
        }
      }
    }

    final errorCount = issues.where((i) => i['severity'] == 'error').length;
    final warningCount = issues.where((i) => i['severity'] == 'warning').length;
    final infoCount = issues.where((i) => i['severity'] == 'info').length;
    return {
      'projectId': e.id,
      'schemaVersion': e.project['version'] ?? 1,
      'revision': version,
      'valid': errorCount == 0,
      'timelineDurationMs': totalMs,
      'canvas': {'width': canvasW, 'height': canvasH},
      'issues': issues,
      'summary': {
        'errorCount': errorCount,
        'warningCount': warningCount,
        'infoCount': infoCount,
        'assetCount': allAssets.length,
        'clipCount': allClips.length,
        'groupCount': allGroups.length,
        'trackCount': allTracks.length,
      },
    };
  }

  Future<Json> handleProjectV2(
    EditorController e,
    String name,
    Json a,
    int version,
    int generation,
  ) async {
    if (name == 'create_ai_placeholder') {
      return _createAiPlaceholder(e, a, version, generation);
    }
    if (name == 'batch_create_placeholders') {
      return _batchCreatePlaceholders(e, a, version, generation);
    }
    if (name == 'commit_asset_upload') {
      return _commitAssetUpload(e, a, version, generation);
    }
    if (const {
      'create_asset_folder',
      'update_asset_folder',
      'delete_asset_folder',
      'update_asset',
      'delete_asset',
    }.contains(name)) {
      return _mutateFoldersAndAssets(e, name, a, version, generation);
    }
    return _mutateProjectV2(e, name, a, version, generation);
  }

  Future<Json> _createAiPlaceholder(
    EditorController e,
    Json a,
    int version,
    int generation,
  ) async {
    await authorize({22}, 'create_ai_placeholder');
    if (a['revision'] != null && a['revision'] != version) {
      invalid('Stale revision');
    }
    final bool preview = a['previewOnly'] ?? true;
    final label = (a['label'] as String).trim();
    if (label.isEmpty) invalid('Asset label must not be empty');
    final durationMs = a['durationMs'] as int;
    final width = (a['width'] as int?) ?? 1920;
    final height = (a['height'] as int?) ?? 1080;
    final prompt = _normalizeOptionalText(a['prompt']);
    final scriptBeatRef = _normalizeOptionalText(a['scriptBeatRef']);
    final transcriptRef = _normalizeOptionalText(a['transcriptRef']);

    if (preview) {
      final proposed = <String, dynamic>{
        'id': newUuid(),
        'kind': 'ai_placeholder',
        'label': label,
        'relativeMediaPath': null,
        'mediaDurationMs': durationMs,
        'width': width,
        'height': height,
        'fps': 30.0,
        'audioRate': 0.0,
        'channels': 0,
        'tracks': <String, Json>{},
        'createdAt': DateTime.now().millisecondsSinceEpoch / 1000.0,
        'origin': 'placeholder',
        if (prompt != null || scriptBeatRef != null || transcriptRef != null)
          'metadata': {
            'prompt': ?prompt,
            'scriptBeatRef': ?scriptBeatRef,
            'transcriptRef': ?transcriptRef,
          },
      };
      final validationError = validateState(
        assets: [...e.assets, proposed],
        tracks: e.tracks,
        clips: e.clips,
        groups: e.groups,
      );
      if (validationError != null) invalid(validationError);
      if (generation != epoch || editor != e || version != e.revision) {
        invalid('Stale project or permissions');
      }
      final proposalId = uniqueId();
      if (e.drafts.length >= 12) e.drafts.remove(e.drafts.keys.first);
      final draft = clone(e.edit);
      draft['assets'] = [...e.assets, proposed];
      draft['tracks'] = e.tracks;
      draft['clips'] = e.clips;
      draft['groups'] = e.groups;
      e.drafts[proposalId] = {
        'edit': draft,
        'rights': [22],
        'export': null,
      };
      return {
        'projectId': e.id,
        'revision': version,
        'proposalId': proposalId,
        'preview': true,
        'asset': _sanitizeProjectAsset(proposed, usedCount: 0),
      };
    }

    _requireEditable(e);
    await e.flush();
    if (generation != epoch || editor != e) {
      invalid('Access changed during operation');
    }
    final raw = await e.api.createAiPlaceholder(
      e.id,
      label,
      durationMs,
      width,
      height,
      prompt,
      scriptBeatRef,
      transcriptRef,
    );
    if (generation != epoch || editor != e) {
      invalid('Access changed during operation');
    }
    final asset = _parseAndVerifyProjectAsset(raw);
    _upsertAssetInEditor(e, asset);
    e.revision++;
    e.saved = e.revision;
    e.lastSavedAt = DateTime.now().toUtc();
    e.refresh();
    return {
      'projectId': e.id,
      'revision': e.revision,
      'preview': false,
      'asset': _sanitizeProjectAsset(
        asset,
        usedCount: clipUsedCount(e.clips, asset['id'] as String),
      ),
      ...e.persistenceState,
    };
  }

  Future<Json> _batchCreatePlaceholders(
    EditorController e,
    Json a,
    int version,
    int generation,
  ) async {
    await authorize({22}, 'batch_create_placeholders');
    if (a['revision'] != null && a['revision'] != version) {
      invalid('Stale revision');
    }
    final bool preview = a['previewOnly'] ?? true;
    final rawItems = List<Json>.from(a['placeholders'] as List);
    final proposed = <Json>[];
    final nowSec = DateTime.now().millisecondsSinceEpoch / 1000.0;
    for (final item in rawItems) {
      final label = (item['label'] as String).trim();
      if (label.isEmpty) invalid('Asset label must not be empty');
      final durationMs = item['durationMs'] as int;
      final width = (item['width'] as int?) ?? e.canvasWidth;
      final height = (item['height'] as int?) ?? e.canvasHeight;
      final prompt = _normalizeOptionalText(item['prompt']);
      final scriptBeatRef = _normalizeOptionalText(item['scriptBeatRef']);
      final transcriptRef = _normalizeOptionalText(item['transcriptRef']);
      proposed.add({
        'id': newUuid(),
        'kind': 'ai_placeholder',
        'label': label,
        'relativeMediaPath': null,
        'mediaDurationMs': durationMs,
        'width': width,
        'height': height,
        'fps': 30.0,
        'audioRate': 0.0,
        'channels': 0,
        'tracks': <String, Json>{},
        'createdAt': nowSec,
        'origin': 'placeholder',
        if (prompt != null || scriptBeatRef != null || transcriptRef != null)
          'metadata': {
            'prompt': ?prompt,
            'scriptBeatRef': ?scriptBeatRef,
            'transcriptRef': ?transcriptRef,
          },
      });
    }
    final validationError = validateState(
      assets: [...e.assets, ...proposed],
      tracks: e.tracks,
      clips: e.clips,
      groups: e.groups,
    );
    if (validationError != null) invalid(validationError);
    if (preview) {
      return {
        'projectId': e.id,
        'revision': version,
        'preview': true,
        'count': proposed.length,
        'assets': [
          for (final asset in proposed)
            _sanitizeProjectAsset(asset, usedCount: 0),
        ],
      };
    }
    _requireEditable(e);
    await e.flush();
    final created = <Json>[];
    for (final item in rawItems) {
      if (generation != epoch || editor != e) {
        invalid('Access changed during operation');
      }
      final raw = await e.api.createAiPlaceholder(
        e.id,
        (item['label'] as String).trim(),
        item['durationMs'] as int,
        (item['width'] as int?) ?? e.canvasWidth,
        (item['height'] as int?) ?? e.canvasHeight,
        _normalizeOptionalText(item['prompt']),
        _normalizeOptionalText(item['scriptBeatRef']),
        _normalizeOptionalText(item['transcriptRef']),
      );
      final asset = _parseAndVerifyProjectAsset(raw);
      _upsertAssetInEditor(e, asset);
      created.add(_sanitizeProjectAsset(asset, usedCount: 0));
    }
    e.revision++;
    e.saved = e.revision;
    e.lastSavedAt = DateTime.now().toUtc();
    e.refresh();
    return {
      'projectId': e.id,
      'revision': e.revision,
      'preview': false,
      'count': created.length,
      'assets': created,
      ...e.persistenceState,
    };
  }

  Future<Json> _commitAssetUpload(
    EditorController e,
    Json a,
    int version,
    int generation,
  ) async {
    await authorize({22}, 'commit_asset_upload');
    final uploadId = a['uploadId'] as String;
    if (activeUploads[uploadId] != e.id) {
      invalid('Unknown or unauthorized uploadId');
    }
    final replaceClipId = _normalizeOptionalText(a['replaceClipId']);
    final replacing = replaceClipId == null ? null : e.clipById(replaceClipId);
    final replacingTrack = trackById(e.tracks, replacing?['trackId']);
    if (replacingTrack?['locked'] == true) {
      invalid(_lockedTrackMessage(replacingTrack!));
    }
    await e.flush();
    if (generation != epoch || editor != e) {
      invalid('Access changed during operation');
    }
    final String raw;
    try {
      raw = await e.api.commitAssetUpload(
        uploadId,
        (a['origin'] as String?) ?? 'ai_generated',
        _normalizeOptionalText(a['prompt']),
        _normalizeOptionalText(a['scriptBeatRef']),
        _normalizeOptionalText(a['transcriptRef']),
        replaceClipId,
      );
    } finally {
      activeUploads.remove(uploadId);
    }
    if (generation != epoch || editor != e) {
      invalid('Access changed during operation');
    }

    final dynamic decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      throw const FormatException('Invalid committed asset response');
    }
    if (decoded is! Map || decoded['asset'] is! Map) {
      throw const FormatException('Invalid committed asset response');
    }
    final asset = _parseAndVerifyProjectAsset(
      jsonEncode(decoded['asset']),
      allowPlaceholder: false,
    );
    Json? replacedClip;
    if (decoded['replacedClip'] != null) {
      if (decoded['replacedClip'] is! Map) {
        throw const FormatException('Invalid replacedClip payload');
      }
      replacedClip = _sanitizeTimelineClip(
        Map<String, dynamic>.from(decoded['replacedClip'] as Map),
      );
      final rId = replacedClip['id'];
      if (rId is! String || rId.isEmpty) {
        throw const FormatException('replacedClip missing id');
      }
    }

    // Sync active editor state with committed asset (and replaced clip if any).
    final assetKey = (asset['id'] as String).toLowerCase();
    final nextAssets = copyItems(e.assets);
    final aIdx = nextAssets.indexWhere(
      (x) => (x['id'] as String?)?.toLowerCase() == assetKey,
    );
    if (aIdx >= 0) {
      nextAssets[aIdx] = clone(asset);
    } else {
      nextAssets.add(clone(asset));
    }

    final nextClips = copyItems(e.clips);
    if (replacedClip != null) {
      final clipKey = (replacedClip['id'] as String).toLowerCase();
      final cIdx = nextClips.indexWhere(
        (c) => (c['id'] as String?)?.toLowerCase() == clipKey,
      );
      if (cIdx >= 0) {
        nextClips[cIdx] = clone(replacedClip);
      } else {
        nextClips.add(clone(replacedClip));
      }
    }

    e.project['version'] = 3;
    e.project['tracks'] = e.tracks;
    e.project['assets'] = [for (final x in nextAssets) clone(x)];
    e.project['clips'] = [for (final x in nextClips) clone(x)];
    e.project['groups'] = [for (final x in e.groups) clone(x)];
    if (nextClips.isNotEmpty) {
      e.project['editedDuration'] = timelineDurationOf(nextClips);
    }
    e.syncV2FromProject();
    e.revision++;
    e.saved = e.revision;
    e.lastSavedAt = DateTime.now().toUtc();
    e.refresh();

    final used = clipUsedCount(e.clips, asset['id'] as String);
    return {
      'projectId': e.id,
      'revision': e.revision,
      'asset': _sanitizeProjectAsset(asset, usedCount: used),
      if (replacedClip != null)
        'replacedClip': _sanitizeTimelineClip(replacedClip),
      ...e.persistenceState,
    };
  }

  Future<Json> _mutateProjectV2(
    EditorController e,
    String name,
    Json a,
    int version,
    int generation,
  ) async {
    _requireEditable(e);
    final bool preview = a['previewOnly'] ?? true;
    await authorize({2, if (!preview) 22}, name);
    if (a['revision'] != null && a['revision'] != version) {
      invalid('Stale revision');
    }

    final nextAssets = copyItems(e.assets);
    final nextClips = copyItems(e.clips);
    final nextGroups = copyItems(e.groups);
    final nextTracks = copyItems(e.tracks);
    final extra = <String, dynamic>{};
    if (trackEdits.contains(name) && !e.isMultiClipProject) {
      invalid('This project does not support tracks');
    }

    Json findTrack() =>
        _requestedTrack({'trackId': a['trackId']}, nextTracks)!;

    Json findAsset(String assetId) {
      final key = assetId.toLowerCase();
      return nextAssets
              .where((x) => (x['id'] as String?)?.toLowerCase() == key)
              .firstOrNull ??
          invalid('Asset not found: $assetId');
    }

    int findClipIndex(String clipId) {
      final key = clipId.toLowerCase();
      final idx = nextClips.indexWhere(
        (c) => (c['id'] as String?)?.toLowerCase() == key,
      );
      if (idx < 0) invalid('Clip not found: $clipId');
      return idx;
    }

    int findGroupIndex(String groupId) {
      final key = groupId.toLowerCase();
      final idx = nextGroups.indexWhere(
        (g) => (g['id'] as String?)?.toLowerCase() == key,
      );
      if (idx < 0) invalid('Group not found: $groupId');
      return idx;
    }

    void detachFromGroups(Set<String> clipIdsLower) {
      nextGroups.removeWhere((g) {
        final remaining = [
          for (final cid in (g['clipIds'] as List? ?? const []))
            if (cid is String && !clipIdsLower.contains(cid.toLowerCase())) cid,
        ];
        if (remaining.isEmpty) return true;
        g['clipIds'] = remaining;
        return false;
      });
    }

    switch (name) {
      case 'add_track':
        final kind = a['kind'] as String;
        final wanted = (a['name'] as String?)?.trim() ?? '';
        final track = makeTrack(
          id: newUuid(),
          kind: kind,
          name: uniqueTrackName(
            nextTracks,
            wanted.isNotEmpty ? wanted : (kind == 'audio' ? 'Audio' : 'Video'),
          ),
          suggestedRole: kind,
        );
        final at = (a['index'] as int?) ?? newTrackIndex(nextTracks, kind);
        nextTracks.add(track);
        moveTrack(nextTracks, track['id'] as String, at);
        extra['trackId'] = track['id'];

      case 'update_track':
        final track = findTrack();
        const settings = [
          'name',
          'color',
          'locked',
          'hidden',
          'muted',
          'solo',
          'syncLock',
          'height',
        ];
        if (!settings.any(a.containsKey)) {
          invalid('Provide at least one of: ${settings.join(', ')}');
        }
        for (final key in settings) {
          if (a.containsKey(key)) track[key] = a[key];
        }
        if (a.containsKey('name')) {
          track['name'] = (a['name'] as String).trim();
        }
        if (a.containsKey('color')) {
          final color = (a['color'] as String).trim();
          track['color'] = color.isEmpty ? null : color;
        }
        extra['trackId'] = track['id'];

      case 'reorder_track':
        final track = findTrack();
        moveTrack(nextTracks, track['id'] as String, a['index'] as int);
        extra['trackId'] = track['id'];

      case 'delete_track':
        final track = findTrack();
        if (track['locked'] == true) invalid(_lockedTrackMessage(track));
        final removedIds = [
          for (final c in nextClips)
            if (_sameTrackId(c['trackId'], track['id'])) c['id'] as String,
        ];
        if (removedIds.isNotEmpty && a['deleteClips'] != true) {
          invalid(
            'Track "${track['name']}" has ${removedIds.length} clip(s). Pass '
            'deleteClips: true to delete them with the track, or move them '
            'first.',
          );
        }
        nextTracks.remove(track);
        nextClips.removeWhere((c) => removedIds.contains(c['id']));
        detachFromGroups({for (final id in removedIds) id.toLowerCase()});
        extra.addAll({
          'trackId': track['id'],
          ..._bounded('removedClipIds', removedIds),
          'removedClipCount': removedIds.length,
          'assetPreserved': true,
        });

      case 'add_clip_to_timeline':
        final asset = findAsset(a['assetId'] as String);
        if (isScriptAsset(asset)) {
          invalid(
            'Scripts are reference assets and cannot be placed on the timeline.',
          );
        }
        final mediaDuration = asset['mediaDurationMs'] as int;
        final sourceStart = (a['sourceStartMs'] as int?) ?? 0;
        final sourceEnd = (a['sourceEndMs'] as int?) ?? mediaDuration;
        if (sourceStart < 0 ||
            sourceEnd <= sourceStart ||
            sourceEnd > mediaDuration) {
          invalid('Invalid source range for asset');
        }
        final clipDuration = sourceEnd - sourceStart;
        final requested = _requestedTrack(a, nextTracks);
        final role = _roleForClip(
          asset,
          a['sourceRole'] as String?,
          requested,
          nextClips,
        );
        var usual = requested ?? trackForRole(nextTracks, nextClips, role);
        final trackCount = nextTracks.length;
        // Music under a voice needs a second track when the usual one is taken.
        if (usual != null && requested == null && role == 'audio') {
          final start = (a['timelineStartMs'] as int?) ?? e.position;
          final end = (a['timelineEndMs'] as int?) ?? start + clipDuration;
          final taken = nextClips.any(
            (c) =>
                _sameTrackId(c['trackId'], usual!['id']) &&
                (c['timelineStartMs'] as int) < end &&
                (c['timelineEndMs'] as int) > start,
          );
          if (taken) {
            usual = e.freeAudioTrack(nextTracks, nextClips, start, end - start);
          }
        }
        final track =
            usual ?? addTrackForRole(role, asset, nextTracks, e.layout);
        if (nextTracks.length > trackCount) {
          extra['createdTrackId'] = track['id'];
        }
        if (requested?['locked'] == true) {
          invalid(_lockedTrackMessage(requested!));
        }
        // A take's camera can live in its own file.
        final takeCameraId = asset['metadata'] is Map
            ? asset['metadata']['takeCameraId']
            : null;
        final cameraAsset =
            role == 'camera' &&
                asset['kind'] == 'screen_camera' &&
                takeCameraId is String
            ? e.assetById(takeCameraId)
            : null;
        final timelineStart =
            (a['timelineStartMs'] as int?) ??
            resolveNonOverlappingStart(
              nextClips,
              track['id'] as String,
              e.position,
              clipDuration,
            );
        final timelineEnd =
            (a['timelineEndMs'] as int?) ?? (timelineStart + clipDuration);
        final overOthers = nextClips.any(
          (c) =>
              (c['timelineStartMs'] as int) < timelineEnd &&
              (c['timelineEndMs'] as int) > timelineStart,
        );
        final muted =
            (a['muted'] as bool?) ??
            !_carriesAudio(asset, role, overOthers: overOthers);
        final volume =
            (a['volume'] as num?)?.toDouble() ?? (muted ? 0.0 : 1.0);
        // A camera filling the canvas would hide the screen recorded with it.
        final own =
            role == 'camera' &&
                asset['kind'] == 'screen_camera' &&
                _coversCanvas(track['frame'] as Json?, e.layout)
            ? recordedFrame(role, asset, e.layout)
            : null;
        final frame = own ?? track['frame'];
        final fill = frame == null ? role == 'camera' : frame['fill'] == true;
        final fitMode =
            (a['fitMode'] as String?) ?? (fill ? 'fill' : 'fit');
        final clip = <String, dynamic>{
          'id': newUuid(),
          'assetId': cameraAsset?['id'] ?? asset['id'],
          'trackId': track['id'],
          'sourceRole': role,
          'sourceStartMs': sourceStart,
          'sourceEndMs': sourceEnd,
          'timelineStartMs': timelineStart,
          'timelineEndMs': timelineEnd,
          'label': a['label'] as String? ?? asset['label'],
          'groupId': null,
          'muted': muted,
          'volume': volume,
          'fitMode': fitMode,
          'layerOverride': own == null
              ? null
              : {...own, 'fill': fitMode == 'fill'},
          'placeholder': asset['kind'] == 'ai_placeholder',
        };
        nextClips.add(clip);
        extra['clip'] = _sanitizeTimelineClip(clip);

      case 'move_clip':
        final idx = findClipIndex(a['clipId'] as String);
        final target = nextClips[idx];
        final origStart = target['timelineStartMs'] as int;
        final newStart = a['timelineStartMs'] as int;
        final requestedTrack = _requestedTrack(a, nextTracks);
        final changesTrack =
            requestedTrack != null &&
            !_sameTrackId(requestedTrack['id'], target['trackId']);
        if (changesTrack) {
          if (requestedTrack['locked'] == true) {
            invalid(_lockedTrackMessage(requestedTrack));
          }
          final audio = isAudioClip(target);
          if (audio != (requestedTrack['kind'] == 'audio')) {
            invalid(
              'Track "${requestedTrack['name']}" is '
              '${audio ? 'a video' : 'an audio'} track and cannot hold '
              '${audio ? 'an audio' : 'a video'} clip.',
            );
          }
        }
        final bool moveGroup = a['moveGroup'] ?? true;
        final groupId = target['groupId'] as String?;

        if (moveGroup && groupId != null) {
          final groupKey = groupId.toLowerCase();
          final members = [
            for (final c in nextClips)
              if ((c['groupId'] as String?)?.toLowerCase() == groupKey) c,
          ];
          if (changesTrack && members.length > 1) {
            invalid(
              'Cannot change track of a multi-clip group with moveGroup: true. '
              'Pass moveGroup: false to move only this clip.',
            );
          }
          if (changesTrack) target['trackId'] = requestedTrack['id'];
          final delta = newStart - origStart;
          for (final m in members) {
            final ms = (m['timelineStartMs'] as int) + delta;
            if (ms < 0) invalid('Move would place a grouped clip before 0 ms');
          }
          for (final m in members) {
            m['timelineStartMs'] = (m['timelineStartMs'] as int) + delta;
            m['timelineEndMs'] = (m['timelineEndMs'] as int) + delta;
          }
        } else {
          final span = (target['timelineEndMs'] as int) - origStart;
          if (changesTrack) target['trackId'] = requestedTrack['id'];
          target['timelineStartMs'] = newStart;
          target['timelineEndMs'] = newStart + span;
        }
        extra['clip'] = _sanitizeTimelineClip(target);

      case 'update_clip':
        final idx = findClipIndex(a['clipId'] as String);
        final target = nextClips[idx];
        for (final key in [
          'label',
          'fitMode',
          'muted',
          'sourceStartMs',
          'sourceEndMs',
          'timelineStartMs',
          'timelineEndMs',
        ]) {
          if (a.containsKey(key)) target[key] = a[key];
        }
        if (a['volume'] != null) {
          target['volume'] = (a['volume'] as num).toDouble();
        }
        if (a.containsKey('layerOverride')) {
          target['layerOverride'] = clone(
            Map<String, dynamic>.from(a['layerOverride'] as Map),
          );
        } else if (a.containsKey('fitMode')) {
          syncFrameFill(target);
        }
        extra['clip'] = _sanitizeTimelineClip(target);

      case 'split_clip':
        final idx = findClipIndex(a['clipId'] as String);
        final target = nextClips[idx];
        final splitMs = a['timestampMs'] as int;
        final tStart = target['timelineStartMs'] as int;
        final tEnd = target['timelineEndMs'] as int;
        if (splitMs <= tStart || splitMs >= tEnd) {
          invalid('timestampMs must lie strictly inside the clip range');
        }
        final bool splitGroup = a['splitGroup'] ?? true;
        final groupId = target['groupId'] as String?;

        if (splitGroup && groupId != null) {
          final groupKey = groupId.toLowerCase();
          final gIdx = nextGroups.indexWhere(
            (g) => (g['id'] as String?)?.toLowerCase() == groupKey,
          );
          final leftIds = <String>[];
          final rightIds = <String>[];
          final rightGroupId = newUuid();
          final members = [
            for (final c in nextClips)
              if ((c['groupId'] as String?)?.toLowerCase() == groupKey) c,
          ];
          Json? targetRight;
          for (final m in members) {
            final ms = m['timelineStartMs'] as int;
            final me = m['timelineEndMs'] as int;
            final ss = m['sourceStartMs'] as int;
            if (splitMs > ms && splitMs < me) {
              final offset = splitMs - ms;
              final right = clone(m);
              final rightId = newUuid();
              right['id'] = rightId;
              right['timelineStartMs'] = splitMs;
              right['sourceStartMs'] = ss + offset;
              right['groupId'] = rightGroupId;
              m['timelineEndMs'] = splitMs;
              m['sourceEndMs'] = ss + offset;
              leftIds.add(m['id'] as String);
              rightIds.add(rightId);
              nextClips.add(right);
              if (m['id'] == target['id']) targetRight = right;
            } else if (me <= splitMs) {
              leftIds.add(m['id'] as String);
            } else {
              m['groupId'] = rightGroupId;
              rightIds.add(m['id'] as String);
            }
          }
          if (gIdx >= 0) {
            final origGroup = nextGroups[gIdx];
            if (leftIds.isEmpty) {
              nextGroups.removeAt(gIdx);
            } else {
              origGroup['clipIds'] = leftIds;
            }
            if (rightIds.isNotEmpty) {
              nextGroups.add({
                'id': rightGroupId,
                'name': '${origGroup['name']} (2)',
                'clipIds': rightIds,
                'color': origGroup['color'],
                'createdAt': DateTime.now().millisecondsSinceEpoch / 1000.0,
              });
              extra['splitGroupId'] = rightGroupId;
            }
          }
          extra['clip'] = _sanitizeTimelineClip(target);
          if (targetRight != null) {
            extra['rightClip'] = _sanitizeTimelineClip(targetRight);
          }
        } else {
          final offset = splitMs - tStart;
          final sStart = target['sourceStartMs'] as int;
          final right = clone(target);
          final rightId = newUuid();
          right['id'] = rightId;
          right['timelineStartMs'] = splitMs;
          right['sourceStartMs'] = sStart + offset;
          right['groupId'] = null;
          target['timelineEndMs'] = splitMs;
          target['sourceEndMs'] = sStart + offset;
          nextClips.add(right);
          extra['clip'] = _sanitizeTimelineClip(target);
          extra['rightClip'] = _sanitizeTimelineClip(right);
        }

      case 'remove_clip':
        final idx = findClipIndex(a['clipId'] as String);
        final target = nextClips[idx];
        final bool deleteGroup = a['deleteGroup'] ?? false;
        final groupId = target['groupId'] as String?;
        final removeIdsLower = <String>{
          (target['id'] as String).toLowerCase(),
        };
        if (deleteGroup && groupId != null) {
          final gKey = groupId.toLowerCase();
          for (final c in nextClips) {
            if ((c['groupId'] as String?)?.toLowerCase() == gKey) {
              removeIdsLower.add((c['id'] as String).toLowerCase());
            }
          }
        }
        final removedIds = <String>[
          for (final c in nextClips)
            if (removeIdsLower.contains((c['id'] as String).toLowerCase()))
              c['id'] as String,
        ];
        nextClips.removeWhere(
          (c) => removeIdsLower.contains((c['id'] as String).toLowerCase()),
        );
        detachFromGroups(removeIdsLower);
        extra.addAll(_bounded('removedClipIds', removedIds));
        extra['assetPreserved'] = true;

      case 'replace_clip_asset':
        final idx = findClipIndex(a['clipId'] as String);
        final target = nextClips[idx];
        final newAsset = findAsset(a['assetId'] as String);
        final newMediaDur = newAsset['mediaDurationMs'] as int;
        final oldTlStart = target['timelineStartMs'] as int;
        final oldTlEnd = target['timelineEndMs'] as int;
        final oldSpan = oldTlEnd - oldTlStart;
        var srcStart = target['sourceStartMs'] as int;
        var srcEnd = target['sourceEndMs'] as int;
        var tlEnd = oldTlEnd;
        if (srcStart >= newMediaDur) {
          srcStart = 0;
          srcEnd = min(oldSpan, newMediaDur);
          tlEnd = oldTlStart + (srcEnd - srcStart);
        } else if (srcEnd > newMediaDur) {
          srcEnd = newMediaDur;
          tlEnd = min(tlEnd, oldTlStart + (srcEnd - srcStart));
        }
        target['assetId'] = newAsset['id'];
        target['sourceStartMs'] = srcStart;
        target['sourceEndMs'] = srcEnd;
        target['timelineEndMs'] = tlEnd;
        target['placeholder'] = newAsset['kind'] == 'ai_placeholder';
        extra['clip'] = _sanitizeTimelineClip(target);

      case 'group_clips':
        final rawIds = List<String>.from(a['clipIds'] as List);
        final seen = <String>{};
        final canonicalIds = <String>[];
        for (final rawId in rawIds) {
          final key = rawId.toLowerCase();
          if (!seen.add(key)) continue;
          final idx = findClipIndex(rawId);
          canonicalIds.add(nextClips[idx]['id'] as String);
        }
        if (canonicalIds.length < 2) {
          invalid('At least 2 distinct clips are required to form a group');
        }
        final color = a['color'] as String?;
        final normalizedColor = (color != null && color.trim().isNotEmpty)
            ? color.trim()
            : null;
        if (normalizedColor != null &&
            !_v2GroupColorPattern.hasMatch(normalizedColor)) {
          invalid('Invalid group color hex: $normalizedColor');
        }
        final idSetLower = {for (final id in canonicalIds) id.toLowerCase()};
        detachFromGroups(idSetLower);
        final newGroupId = newUuid();
        for (final c in nextClips) {
          if (idSetLower.contains((c['id'] as String).toLowerCase())) {
            c['groupId'] = newGroupId;
          }
        }
        final trimmedName = (a['name'] as String?)?.trim();
        final newGroup = <String, dynamic>{
          'id': newGroupId,
          'name': (trimmedName != null && trimmedName.isNotEmpty)
              ? trimmedName
              : 'Group ${nextGroups.length + 1}',
          'clipIds': canonicalIds,
          'color': normalizedColor,
          'createdAt': DateTime.now().millisecondsSinceEpoch / 1000.0,
        };
        nextGroups.add(newGroup);
        extra['groupId'] = newGroupId;
        extra['group'] = _sanitizeClipGroup(newGroup);

      case 'ungroup_clips':
        final gIdx = findGroupIndex(a['groupId'] as String);
        final groupId = nextGroups[gIdx]['id'] as String;
        final gKey = groupId.toLowerCase();
        nextGroups.removeAt(gIdx);
        for (final c in nextClips) {
          if ((c['groupId'] as String?)?.toLowerCase() == gKey) {
            c['groupId'] = null;
          }
        }
        extra['groupId'] = groupId;

      case 'update_group':
        final gIdx = findGroupIndex(a['groupId'] as String);
        final target = nextGroups[gIdx];
        if (!a.containsKey('name') && !a.containsKey('color')) {
          invalid('Provide name and/or color to update the group');
        }
        if (a.containsKey('name')) {
          final trimmed = (a['name'] as String).trim();
          if (trimmed.isEmpty) invalid('Group name must not be empty');
          target['name'] = trimmed;
        }
        if (a.containsKey('color')) {
          final rawColor = (a['color'] as String).trim();
          if (rawColor.isEmpty) {
            target['color'] = null;
          } else if (!_v2GroupColorPattern.hasMatch(rawColor)) {
            invalid('Invalid group color hex: $rawColor');
          } else {
            target['color'] = rawColor;
          }
        }
        extra['groupId'] = target['id'];
        extra['group'] = _sanitizeClipGroup(target);

      default:
        invalid('Unknown timeline edit');
    }

    final validationError = e.lockedTrackError(nextClips) ?? validateState(
      assets: nextAssets,
      tracks: nextTracks,
      clips: nextClips,
      groups: nextGroups,
    );
    if (validationError != null) invalid(validationError);

    if (generation != epoch ||
        editor != e ||
        version != e.revision ||
        e.blocked) {
      invalid('Stale project or permissions');
    }

    final timelineDurationMs = timelineDurationOf(nextClips);
    final summary = <String, dynamic>{
      if (a['detail'] == 'full') ...{
        'previousClips': [
          for (final c in _sortClipsByTimeline(e.clips))
            _sanitizeTimelineClip(c),
        ],
        'proposedClips': [
          for (final c in _sortClipsByTimeline(nextClips))
            _sanitizeTimelineClip(c),
        ],
        'previousGroups': [for (final g in e.groups) _sanitizeClipGroup(g)],
        'proposedGroups': [for (final g in nextGroups) _sanitizeClipGroup(g)],
        'previousTracks': _publicTracks(e.tracks, e.clips),
        'proposedTracks': _publicTracks(nextTracks, nextClips),
      },
      ..._changesBetween(
        {'clips': e.clips, 'tracks': e.tracks, 'groups': e.groups},
        {'clips': nextClips, 'tracks': nextTracks, 'groups': nextGroups},
      ),
      'beforeMs': timelineDurationOf(e.clips),
      'afterMs': timelineDurationMs,
      'timelineDurationMs': timelineDurationMs,
    };
    final changedTrack = trackById(nextTracks, extra['trackId']);
    if (changedTrack != null) {
      extra['track'] = _publicTrack(changedTrack, nextTracks, nextClips);
    }

    if (preview) {
      final proposalId = uniqueId();
      if (e.drafts.length >= 12) e.drafts.remove(e.drafts.keys.first);
      final draft = clone(e.edit);
      draft['assets'] = [for (final x in nextAssets) clone(x)];
      draft['tracks'] = [for (final x in nextTracks) clone(x)];
      draft['clips'] = [for (final x in nextClips) clone(x)];
      draft['groups'] = [for (final x in nextGroups) clone(x)];
      e.drafts[proposalId] = {
        'edit': draft,
        'rights': [2, 22],
        'export': null,
      };
      return {
        'projectId': e.id,
        'revision': version,
        'proposalId': proposalId,
        'preview': true,
        ...summary,
        ...extra,
      };
    }

    e.project['version'] = 3;
    e.change((state) {
      state['assets'] = [for (final x in nextAssets) clone(x)];
      state['tracks'] = [for (final x in nextTracks) clone(x)];
      state['clips'] = [for (final x in nextClips) clone(x)];
      state['groups'] = [for (final x in nextGroups) clone(x)];
    });
    _pruneEditorSelectionV2(e);
    return {
      'projectId': e.id,
      'revision': e.revision,
      'preview': false,
      ...summary,
      ...extra,
    };
  }

  // ==========================================================================
  // Phase 11: Asset Folders, Asset Update/Delete, Metadata & Thumbnail Tools
  // ==========================================================================

  Future<Json> _mutateFoldersAndAssets(
    EditorController e,
    String name,
    Json a,
    int version,
    int generation,
  ) async {
    _requireEditable(e);
    final bool preview = a['previewOnly'] ?? true;
    await authorize({2, if (!preview) 22}, name);
    if (a['revision'] != null && a['revision'] != version) {
      invalid('Stale revision');
    }

    final nextFolders = _foldersOf(e);
    final nextAssets = copyItems(e.assets);
    final nextClips = e.clips;

    int findFolderIndex(String folderId) {
      final key = folderId.toLowerCase();
      final idx = nextFolders.indexWhere(
        (f) => (f['id'] as String?)?.toLowerCase() == key,
      );
      if (idx < 0) invalid('Asset folder not found: $folderId');
      return idx;
    }

    int findAssetIndex(String assetId) {
      final key = assetId.toLowerCase();
      final idx = nextAssets.indexWhere(
        (x) => (x['id'] as String?)?.toLowerCase() == key,
      );
      if (idx < 0) invalid('Asset not found: $assetId');
      return idx;
    }

    Json sanitizeFolder(Json f) {
      final fid = (f['id'] as String? ?? '').toLowerCase();
      return {
        'id': f['id'],
        'name': f['name'],
        'parentId': f['parentId'],
        'createdAt': f['createdAt'],
        'itemCount': nextAssets
            .where(
              (x) =>
                  x['folderId'] is String &&
                  (x['folderId'] as String).toLowerCase() == fid,
            )
            .length,
        'subfolderCount': nextFolders
            .where(
              (x) =>
                  x['parentId'] is String &&
                  (x['parentId'] as String).toLowerCase() == fid,
            )
            .length,
      };
    }

    switch (name) {
      case 'create_asset_folder':
        final trimmedName = (a['name'] as String).trim();
        if (trimmedName.isEmpty ||
            utf8.encode(trimmedName).length > maxFolderNameBytes) {
          invalid(
            'Folder name must be non-empty and at most $maxFolderNameBytes UTF-8 bytes.',
          );
        }
        String? parentId;
        if (a['parentId'] != null) {
          final pIdx = findFolderIndex(a['parentId'] as String);
          parentId = nextFolders[pIdx]['id'] as String;
        }
        if (nextFolders.length >= maxAssetFolders) {
          invalid('Too many asset folders (maximum $maxAssetFolders).');
        }
        final folder = <String, dynamic>{
          'id': newUuid(),
          'name': trimmedName,
          'parentId': parentId,
          'createdAt': DateTime.now().millisecondsSinceEpoch / 1000.0,
        };
        final candidateFolders = [...nextFolders, folder];
        final err = validateAssetFolders(
          folders: candidateFolders,
          assets: nextAssets,
        );
        if (err != null) invalid(err);
        if (generation != epoch ||
            editor != e ||
            version != e.revision ||
            e.blocked) {
          invalid('Stale project or permissions');
        }
        if (!preview) {
          e.project['version'] = 3;
          e.change((state) {
            state['assetFolders'] = [
              for (final f in candidateFolders) clone(f),
            ];
            if (!state.containsKey('assets')) state['assets'] = nextAssets;
            if (!state.containsKey('tracks')) state['tracks'] = e.tracks;
            if (!state.containsKey('clips')) state['clips'] = nextClips;
            if (!state.containsKey('groups')) state['groups'] = e.groups;
          });
          e.project['assetFolders'] = [
            for (final f in candidateFolders) clone(f),
          ];
        }
        return {
          'projectId': e.id,
          'revision': preview ? version : e.revision,
          'preview': preview,
          'folder': {
            'id': folder['id'],
            'name': folder['name'],
            'parentId': folder['parentId'],
            'createdAt': folder['createdAt'],
            'itemCount': 0,
            'subfolderCount': 0,
          },
          'count': candidateFolders.length,
        };

      case 'update_asset_folder':
        final idx = findFolderIndex(a['folderId'] as String);
        final target = nextFolders[idx];
        final hasMoveToRoot = a['moveToRoot'] == true;
        if (!a.containsKey('name') &&
            !a.containsKey('parentId') &&
            !hasMoveToRoot) {
          invalid('Provide name, parentId or moveToRoot to update the folder.');
        }
        if (a.containsKey('name')) {
          final trimmedName = (a['name'] as String).trim();
          if (trimmedName.isEmpty ||
              utf8.encode(trimmedName).length > maxFolderNameBytes) {
            invalid(
              'Folder name must be non-empty and at most $maxFolderNameBytes UTF-8 bytes.',
            );
          }
          target['name'] = trimmedName;
        }
        if (hasMoveToRoot) {
          target['parentId'] = null;
        } else if (a['parentId'] != null) {
          final pIdx = findFolderIndex(a['parentId'] as String);
          target['parentId'] = nextFolders[pIdx]['id'] as String;
        }
        final err = validateAssetFolders(
          folders: nextFolders,
          assets: nextAssets,
        );
        if (err != null) invalid(err);
        if (generation != epoch ||
            editor != e ||
            version != e.revision ||
            e.blocked) {
          invalid('Stale project or permissions');
        }
        if (!preview) {
          e.project['version'] = 3;
          e.change((state) {
            state['assetFolders'] = [for (final f in nextFolders) clone(f)];
            if (!state.containsKey('assets')) state['assets'] = nextAssets;
            if (!state.containsKey('tracks')) state['tracks'] = e.tracks;
            if (!state.containsKey('clips')) state['clips'] = nextClips;
            if (!state.containsKey('groups')) state['groups'] = e.groups;
          });
          e.project['assetFolders'] = [for (final f in nextFolders) clone(f)];
        }
        return {
          'projectId': e.id,
          'revision': preview ? version : e.revision,
          'preview': preview,
          'folder': sanitizeFolder(target),
        };

      case 'delete_asset_folder':
        final folderId = a['folderId'] as String;
        final onNonEmpty = (a['onNonEmpty'] as String?) ?? 'move_to_root';
        final moveContentsTo = a['moveContentsTo'] as String?;
        final result = deleteAssetFolderFromState(
          folders: nextFolders,
          assets: nextAssets,
          clips: nextClips,
          folderId: folderId,
          onNonEmpty: onNonEmpty,
          moveContentsTo: moveContentsTo,
        );
        if (result.deletedAssetIds.isNotEmpty) {
          for (final aid in result.deletedAssetIds) {
            if (clipUsedCount(nextClips, aid) > 0) {
              invalid(
                'Cannot delete asset $aid because it is still referenced by timeline clips.',
              );
            }
          }
        }
        final err = validateAssetFolders(
          folders: result.folders,
          assets: result.assets,
        );
        if (err != null) invalid(err);
        if (generation != epoch ||
            editor != e ||
            version != e.revision ||
            e.blocked) {
          invalid('Stale project or permissions');
        }
        if (!preview) {
          for (final aid in result.deletedAssetIds) {
            await e.api.deleteAsset(e.id, aid);
          }
          if (generation != epoch || editor != e) {
            invalid('Access changed during operation');
          }
          final deletedLower = {
            for (final aid in result.deletedAssetIds) aid.toLowerCase(),
          };
          e.project['version'] = 3;
          e.project['assetFolders'] = [
            for (final f in result.folders) clone(f),
          ];
          e.project['assets'] = [for (final x in result.assets) clone(x)];
          e.change((state) {
            state['assetFolders'] = [
              for (final f in result.folders) clone(f),
            ];
            state['assets'] = [for (final x in result.assets) clone(x)];
            if (!state.containsKey('tracks')) state['tracks'] = e.tracks;
            if (!state.containsKey('clips')) state['clips'] = nextClips;
            if (!state.containsKey('groups')) state['groups'] = e.groups;
          });
          if (deletedLower.isNotEmpty) {
            for (final stack in [e.history.undoStack, e.history.redoStack]) {
              for (final snap in stack) {
                if (!snap.containsKey('assets')) continue;
                final list = assetsOf(snap)
                  ..removeWhere(
                    (x) =>
                        x['id'] is String &&
                        deletedLower.contains((x['id'] as String).toLowerCase()),
                  );
                snap['assets'] = list;
              }
            }
          }
          e.syncV2FromProject();
          e.refresh();
        }
        return {
          'projectId': e.id,
          'revision': preview ? version : e.revision,
          'preview': preview,
          'folderId': folderId,
          ..._bounded('deletedFolderIds', result.deletedFolderIds),
          ..._bounded('deletedAssetIds', result.deletedAssetIds),
          'count': result.folders.length,
        };

      case 'update_asset':
        final idx = findAssetIndex(a['assetId'] as String);
        final target = nextAssets[idx];
        final hasMoveToRoot = a['moveToRoot'] == true;
        if (!a.containsKey('label') &&
            !a.containsKey('folderId') &&
            !hasMoveToRoot &&
            !a.containsKey('prompt') &&
            !a.containsKey('scriptBeatRef') &&
            !a.containsKey('transcriptRef')) {
          invalid(
            'Provide label, folderId, moveToRoot, prompt, scriptBeatRef or transcriptRef.',
          );
        }
        if (a.containsKey('label')) {
          final trimmedLabel = (a['label'] as String).trim();
          if (trimmedLabel.isEmpty ||
              utf8.encode(trimmedLabel).length > 200) {
            invalid('Asset label must be non-empty and at most 200 UTF-8 bytes.');
          }
          target['label'] = trimmedLabel;
        }
        if (hasMoveToRoot) {
          target['folderId'] = null;
        } else if (a['folderId'] != null) {
          final fIdx = findFolderIndex(a['folderId'] as String);
          target['folderId'] = nextFolders[fIdx]['id'] as String;
        }
        if (a.containsKey('prompt') ||
            a.containsKey('scriptBeatRef') ||
            a.containsKey('transcriptRef')) {
          final meta = target['metadata'] is Map
              ? clone(Map<String, dynamic>.from(target['metadata'] as Map))
              : <String, dynamic>{};
          if (a.containsKey('prompt')) {
            final prompt = _normalizeOptionalText(a['prompt']);
            if (prompt == null) {
              meta.remove('prompt');
            } else if (utf8.encode(prompt).length > 8000) {
              invalid('Asset prompt must be at most 8000 UTF-8 bytes.');
            } else {
              meta['prompt'] = prompt;
            }
          }
          if (a.containsKey('scriptBeatRef')) {
            final ref = _normalizeOptionalText(a['scriptBeatRef']);
            if (ref == null) {
              meta.remove('scriptBeatRef');
            } else if (utf8.encode(ref).length > 512) {
              invalid('Asset scriptBeatRef must be at most 512 UTF-8 bytes.');
            } else {
              meta['scriptBeatRef'] = ref;
            }
          }
          if (a.containsKey('transcriptRef')) {
            final ref = _normalizeOptionalText(a['transcriptRef']);
            if (ref == null) {
              meta.remove('transcriptRef');
            } else if (utf8.encode(ref).length > 512) {
              invalid('Asset transcriptRef must be at most 512 UTF-8 bytes.');
            } else {
              meta['transcriptRef'] = ref;
            }
          }
          if (meta.isEmpty) {
            target.remove('metadata');
          } else {
            target['metadata'] = meta;
          }
        }
        final err = validateAssetFolders(
          folders: nextFolders,
          assets: nextAssets,
        );
        if (err != null) invalid(err);
        if (generation != epoch ||
            editor != e ||
            version != e.revision ||
            e.blocked) {
          invalid('Stale project or permissions');
        }
        if (!preview) {
          _upsertAssetInEditor(e, target);
          e.change((state) {
            state['assets'] = [for (final x in nextAssets) clone(x)];
            if (!state.containsKey('assetFolders')) {
              state['assetFolders'] = [for (final f in nextFolders) clone(f)];
            }
            if (!state.containsKey('tracks')) state['tracks'] = e.tracks;
            if (!state.containsKey('clips')) state['clips'] = nextClips;
            if (!state.containsKey('groups')) state['groups'] = e.groups;
          });
        }
        final used = clipUsedCount(nextClips, target['id'] as String);
        return {
          'projectId': e.id,
          'revision': preview ? version : e.revision,
          'preview': preview,
          'asset': _sanitizeProjectAsset(target, usedCount: used),
        };

      case 'delete_asset':
        final idx = findAssetIndex(a['assetId'] as String);
        final target = nextAssets[idx];
        final assetId = target['id'] as String;
        final used = clipUsedCount(nextClips, assetId);
        if (used > 0) {
          invalid(
            'Cannot delete asset $assetId because it is referenced by $used timeline clip(s).',
          );
        }
        if (generation != epoch ||
            editor != e ||
            version != e.revision ||
            e.blocked) {
          invalid('Stale project or permissions');
        }
        if (!preview) {
          await e.flush();
          await e.api.deleteAsset(e.id, assetId);
          if (generation != epoch || editor != e) {
            invalid('Access changed during operation');
          }
          final key = assetId.toLowerCase();
          nextAssets.removeAt(idx);
          e.project['assets'] = [for (final x in nextAssets) clone(x)];
          if (e.history.value.containsKey('assets')) {
            e.history.value['assets'] = [
              for (final x in nextAssets) clone(x),
            ];
          }
          for (final stack in [e.history.undoStack, e.history.redoStack]) {
            for (final snap in stack) {
              if (!snap.containsKey('assets')) continue;
              final list = assetsOf(snap)
                ..removeWhere(
                  (x) => (x['id'] as String?)?.toLowerCase() == key,
                );
              snap['assets'] = list;
            }
          }
          e.syncV2FromProject();
          e.revision++;
          e.saved = e.revision;
          e.lastSavedAt = DateTime.now().toUtc();
          e.refresh();
        }
        return {
          'projectId': e.id,
          'revision': preview ? version : e.revision,
          'preview': preview,
          'assetId': assetId,
          'deleted': !preview,
        };
    }
    invalid('Unknown folder/asset tool');
  }
}

const _maxThumbnailBytes = 10485760;
const _maxThumbnailChunkBytes = 65536;
const _maxInlineThumbnailBytes = 49152;

extension ProjectMetadataAndThumbnailTools on Integration {
  Future<Json> handleProjectMetadata(
    EditorController e,
    String name,
    Json a,
    int version,
    int generation,
  ) async {
    final bool preview = a['previewOnly'] ?? true;
    await authorize({preview ? 2 : 13}, name);
    if (a['revision'] != null && a['revision'] != version) {
      invalid('Stale revision');
    }

    final currentName = e.project['name'] as String? ?? '';
    final currentDescription = e.project['description'] as String? ?? '';
    final rawCurrentTags = e.project['tags'];
    final currentTags = rawCurrentTags is List
        ? [for (final t in rawCurrentTags) if (t is String) t]
        : <String>[];

    final requestedName = (a['title'] as String?) ?? (a['name'] as String?);
    final nextName = requestedName != null ? requestedName.trim() : currentName;
    if (nextName.isEmpty) {
      invalid('Project title/name must not be empty.');
    }

    final nextDescription = a.containsKey('description')
        ? (a['description'] as String)
        : currentDescription;
    if (nextDescription.length > maxDescriptionChars ||
        utf8.encode(nextDescription).length > maxDescriptionBytes) {
      invalid(
        'Project description exceeds maximum length ($maxDescriptionChars chars / $maxDescriptionBytes UTF-8 bytes).',
      );
    }

    List<String> workingTags = a.containsKey('tags')
        ? List<String>.from(a['tags'] as List)
        : List<String>.from(currentTags);
    if (a['addTags'] is List) {
      workingTags.addAll(List<String>.from(a['addTags'] as List));
    }
    if (a['removeTags'] is List) {
      final removeLower = {
        for (final t in List<String>.from(a['removeTags'] as List))
          t.trim().toLowerCase(),
      };
      workingTags = [
        for (final t in workingTags)
          if (!removeLower.contains(t.trim().toLowerCase())) t,
      ];
    }
    final nextTags = normalizeProjectTags(workingTags);

    if (generation != epoch || editor != e || version != e.revision) {
      invalid('Stale project or permissions');
    }

    final previous = {
      'title': currentName,
      'name': currentName,
      'description': currentDescription,
      'tags': currentTags,
    };
    final proposed = {
      'title': nextName,
      'name': nextName,
      'description': nextDescription,
      'tags': nextTags,
    };

    if (!preview) {
      await e.flush();
      if (generation != epoch || editor != e) {
        invalid('Access changed during operation');
      }
      await e.api.updateProjectMetadata(
        e.id,
        nextName,
        nextDescription,
        nextTags,
      );
      if (generation != epoch || editor != e) {
        invalid('Access changed during operation');
      }
      e.project['name'] = nextName;
      e.project['description'] = nextDescription;
      e.project['tags'] = nextTags;
      e.revision++;
      e.saved = e.revision;
      e.lastSavedAt = DateTime.now().toUtc();
      e.refresh();
    }

    return {
      'projectId': e.id,
      'revision': preview ? version : e.revision,
      'preview': preview,
      'title': nextName,
      'name': nextName,
      'description': nextDescription,
      'tags': nextTags,
      'previous': previous,
      'proposed': proposed,
      if (!preview) ...e.persistenceState,
    };
  }

  Future<Json> handleThumbnail(
    EditorController e,
    String name,
    Json a,
    int version,
    int generation,
  ) async {
    switch (name) {
      case 'begin_thumbnail_upload':
        await _authorizeEither(13, 22, name);
        final expectedBytes = a['expectedBytes'] as int;
        if (expectedBytes < 1 || expectedBytes > _maxThumbnailBytes) {
          invalid('expectedBytes must be between 1 and $_maxThumbnailBytes');
        }
        final uploadId = await e.api.beginThumbnailUpload(
          e.id,
          a['mimeType'] as String,
          expectedBytes,
        );
        if (generation != epoch || editor != e) {
          try {
            await e.api.abortThumbnailUpload(uploadId);
          } catch (_) {}
          invalid('Access changed during operation');
        }
        activeUploads[uploadId] = e.id;
        return {
          'projectId': e.id,
          'uploadId': uploadId,
          'mimeType': a['mimeType'],
          'expectedBytes': expectedBytes,
          'maxChunkBytes': _maxThumbnailChunkBytes,
          'revision': version,
        };

      case 'append_thumbnail_chunk':
        await _authorizeEither(13, 22, name);
        final uploadId = a['uploadId'] as String;
        if (activeUploads[uploadId] != e.id) {
          invalid('Unknown or unauthorized uploadId');
        }
        final chunk = _decodeStrictBase64(
          a['dataBase64'] as String,
          maxBytes: _maxThumbnailChunkBytes,
        );
        final written = await e.api.appendThumbnailChunk(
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

      case 'commit_thumbnail_upload':
        await _authorizeEither(13, 22, name);
        final uploadId = a['uploadId'] as String;
        if (activeUploads[uploadId] != e.id) {
          invalid('Unknown or unauthorized uploadId');
        }
        final String raw;
        try {
          raw = await e.api.commitThumbnailUpload(uploadId);
        } finally {
          activeUploads.remove(uploadId);
        }
        if (generation != epoch || editor != e) {
          invalid('Access changed during operation');
        }
        final thumbPath = _parseCommittedThumbnailPath(raw);
        e.project['customThumbnailPath'] = thumbPath;
        e.thumbnailVersion++;
        e.revision++;
        e.saved = e.revision;
        e.lastSavedAt = DateTime.now().toUtc();
        e.refresh();
        return {
          'projectId': e.id,
          'hasCustomThumbnail': true,
          'customThumbnailPath': thumbPath,
          'revision': e.revision,
          ...e.persistenceState,
        };

      case 'abort_thumbnail_upload':
        await _authorizeEither(13, 22, name);
        final uploadId = a['uploadId'] as String;
        if (activeUploads[uploadId] != e.id) {
          invalid('Unknown or unauthorized uploadId');
        }
        try {
          await e.api.abortThumbnailUpload(uploadId);
        } finally {
          activeUploads.remove(uploadId);
        }
        return {
          'projectId': e.id,
          'uploadId': uploadId,
          'aborted': true,
          'revision': version,
        };

      case 'set_project_thumbnail':
        await _authorizeEither(13, 22, name);
        final bytes = _decodeStrictBase64(
          a['dataBase64'] as String,
          maxBytes: _maxInlineThumbnailBytes,
        );
        final uploadId = await e.api.beginThumbnailUpload(
          e.id,
          a['mimeType'] as String,
          bytes.length,
        );
        if (generation != epoch || editor != e) {
          try {
            await e.api.abortThumbnailUpload(uploadId);
          } catch (_) {}
          invalid('Access changed during operation');
        }
        activeUploads[uploadId] = e.id;
        final String raw;
        try {
          await e.api.appendThumbnailChunk(uploadId, 0, bytes);
          if (generation != epoch || editor != e) {
            invalid('Access changed during operation');
          }
          raw = await e.api.commitThumbnailUpload(uploadId);
        } catch (_) {
          try {
            await e.api.abortThumbnailUpload(uploadId);
          } catch (_) {}
          rethrow;
        } finally {
          activeUploads.remove(uploadId);
        }
        if (generation != epoch || editor != e) {
          invalid('Access changed during operation');
        }
        final thumbPath = _parseCommittedThumbnailPath(raw);
        e.project['customThumbnailPath'] = thumbPath;
        e.thumbnailVersion++;
        e.revision++;
        e.saved = e.revision;
        e.lastSavedAt = DateTime.now().toUtc();
        e.refresh();
        return {
          'projectId': e.id,
          'hasCustomThumbnail': true,
          'customThumbnailPath': thumbPath,
          'bytes': bytes.length,
          'revision': e.revision,
          ...e.persistenceState,
        };

      case 'set_thumbnail_from_asset':
        await _authorizeEither(13, 22, name);
        final wanted = (a['assetId'] as String).toLowerCase();
        final asset = e.assets
            .where((x) => (x['id'] as String).toLowerCase() == wanted)
            .firstOrNull;
        if (asset == null) {
          invalid('Unknown asset. Get assetId from list_project_assets.');
        }
        if (asset['kind'] != 'image') {
          invalid(
            'This asset is not an image (kind: ${asset['kind']}). Choose a '
            'PNG, JPEG or WebP asset.',
          );
        }
        final String raw;
        try {
          raw = await e.api.setThumbnailFromAsset(e.id, asset['id'] as String);
        } on PlatformException catch (error) {
          invalid(errorText(error, 'The thumbnail could not be set.'));
        }
        if (generation != epoch || editor != e) {
          invalid('Access changed during operation');
        }
        final thumbPath = _parseCommittedThumbnailPath(raw);
        e.project['customThumbnailPath'] = thumbPath;
        e.thumbnailVersion++;
        e.revision++;
        e.saved = e.revision;
        e.lastSavedAt = DateTime.now().toUtc();
        e.refresh();
        return {
          'projectId': e.id,
          'assetId': asset['id'],
          'hasCustomThumbnail': true,
          'customThumbnailPath': thumbPath,
          'width': asset['width'],
          'height': asset['height'],
          'revision': e.revision,
          ...e.persistenceState,
        };

      case 'clear_project_thumbnail':
        final bool preview = a['previewOnly'] ?? true;
        if (preview) {
          await authorize({2}, name);
        } else {
          await _authorizeEither(13, 22, name);
        }
        if (a['revision'] != null && a['revision'] != version) {
          invalid('Stale revision');
        }
        if (generation != epoch || editor != e || version != e.revision) {
          invalid('Stale project or permissions');
        }
        if (!preview) {
          await e.api.clearProjectThumbnail(e.id);
          if (generation != epoch || editor != e) {
            invalid('Access changed during operation');
          }
          e.project['customThumbnailPath'] = null;
          e.thumbnailVersion++;
          e.revision++;
          e.saved = e.revision;
          e.lastSavedAt = DateTime.now().toUtc();
          e.refresh();
        }
        final currentThumb = e.project['customThumbnailPath'];
        return {
          'projectId': e.id,
          'preview': preview,
          'hasCustomThumbnail':
              currentThumb is String &&
              isValidThumbnailRelativePath(currentThumb),
          'revision': preview ? version : e.revision,
          if (!preview) ...e.persistenceState,
        };
    }
    invalid('Unknown thumbnail tool');
  }

  String _parseCommittedThumbnailPath(String rawJson) {
    final dynamic decoded;
    try {
      decoded = jsonDecode(rawJson);
    } on FormatException {
      throw const FormatException('Invalid committed thumbnail response');
    }
    if (decoded is! Map) {
      throw const FormatException('Invalid committed thumbnail response');
    }
    final path = decoded['customThumbnailPath'];
    if (path is! String || !isValidThumbnailRelativePath(path)) {
      throw const FormatException('Invalid customThumbnailPath');
    }
    return path;
  }
}
