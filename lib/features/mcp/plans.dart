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
