import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:recedit/features/editor/domain/edit_model.dart';
import 'package:recedit/features/editor/domain/track_model.dart';

String uuid(int n) =>
    '00000000-0000-4000-8000-${n.toString().padLeft(12, '0')}';

Json v2Clip(
  int n,
  String lane,
  int start,
  int end,
  int z, {
  Json? frame,
  String fit = 'fit',
}) => {
  'id': uuid(n),
  'assetId': uuid(900),
  'track': lane,
  'sourceStartMs': 0,
  'sourceEndMs': end - start,
  'timelineStartMs': start,
  'timelineEndMs': end,
  'label': null,
  'groupId': null,
  'muted': lane != 'audio',
  'volume': lane == 'audio' ? 1.0 : 0.0,
  'fitMode': fit,
  'layerOverride': frame,
  'zIndex': z,
  'placeholder': false,
};

/// The v2 Mac drawing order, written out separately from the migration.
List<String> v2Order(List<Json> clips, int ms) {
  const lanes = {'main': 0, 'screen': 0, 'camera': 1, 'overlay': 2};
  final at =
      [
        for (final c in clips)
          if (c['track'] != 'audio' &&
              c['timelineStartMs'] <= ms &&
              c['timelineEndMs'] > ms)
            c,
      ]..sort((a, b) {
        if (a['zIndex'] != b['zIndex']) {
          return (a['zIndex'] as int).compareTo(b['zIndex'] as int);
        }
        final p = lanes[a['track']]!.compareTo(lanes[b['track']]!);
        return p != 0 ? p : (a['id'] as String).compareTo(b['id'] as String);
      });
  return [for (final c in at) c['id'] as String];
}

Json v2Frame(Json c, Json layout) {
  if (c['layerOverride'] != null) return c['layerOverride'] as Json;
  final base = switch (c['track']) {
    'screen' || 'overlay' => clone(layout['screen'] as Json),
    'camera' => clone(layout['camera'] as Json),
    _ => fullCanvasFrame(layout),
  };
  return base..['fill'] = c['fitMode'] == 'fill';
}

void main() {
  final layout = builtins()[tutorial]!;
  Json fixture(String name) =>
      jsonDecode(File('test/fixtures/$name').readAsStringSync()) as Json;
  List<Json> list(Object? v) => [for (final e in v as List) e as Json];
  var next = 0;
  String newId() => uuid(5000 + next++);
  setUp(() => next = 0);

  group('shared fixtures', () {
    for (final c in list(fixture('track_stacking.json')['cases'])) {
      test('stacking: ${c['name']}', () {
        final tracks = list(c['tracks']), clips = list(c['clips']);
        expect(validateTracks(tracks, clips), isNull);
        for (final e in list(c['expect'])) {
          expect([
            for (final p in pictureClipsAt(tracks, clips, e['timeMs'] as int))
              p['id'],
          ], e['backToFront']);
        }
        expect(
          {for (final a in audibleClips(tracks, clips)) a['id']},
          {...c['audible'] as List},
        );
      });
    }
    for (final c in list(fixture('track_migration.json')['cases'])) {
      test('migration: ${c['name']}', () {
        final project = clone(c['input'] as Json);
        migrateTracksToV3(project);
        expect(project['version'], 3);
        expect(jsonDecode(jsonEncode(project['tracks'])), c['tracks']);
        expect(jsonDecode(jsonEncode(project['clips'])), c['clips']);
      });
    }
  });

  test('migration never changes the picture', () {
    final random = Random(7);
    for (var round = 0; round < 400; round++) {
      final clips = <Json>[];
      var n = 1;
      for (final lane in ['main', 'screen', 'camera', 'overlay', 'audio']) {
        var at = random.nextInt(500);
        for (var i = random.nextInt(5); i > 0; i--) {
          final end = at + 100 + random.nextInt(900);
          final frame = random.nextInt(3) == 0
              ? (layer(random.nextInt(2) * 10.0, 0, 300, 200)
                  ..['fill'] = random.nextBool())
              : null;
          clips.add(
            v2Clip(
              n++,
              lane,
              at,
              end,
              random.nextInt(4),
              frame: lane == 'audio' ? null : frame,
              fit: random.nextBool() ? 'fill' : 'fit',
            ),
          );
          at = end + random.nextInt(2) * random.nextInt(400);
        }
      }
      final before = [for (final c in clips) clone(c)];
      final after = [for (final c in clips) clone(c)];
      final tracks = migrateClipsToTracks(
        projectId: 'p',
        clips: after,
        layout: layout,
      );
      expect(validateTracks(tracks, after), isNull);
      expect(hasSameTrackOverlap(after), isFalse);
      for (var ms = 0; ms < 5000; ms += 50) {
        expect(
          [for (final c in pictureClipsAt(tracks, after, ms)) c['id']],
          v2Order(before, ms),
          reason: 'round $round at $ms ms',
        );
      }
      for (final (i, c) in before.indexed) {
        if (c['track'] == 'audio') continue;
        expect(
          resolveClipFrame(after[i], tracks, layout),
          v2Frame(c, layout),
          reason: 'round $round clip $i',
        );
      }
    }
  });

  test('v3 projects are left alone', () {
    final project = <String, dynamic>{'version': 3, 'tracks': [], 'clips': []};
    final before = jsonEncode(project);
    migrateTracksToV3(project);
    expect(jsonEncode(project), before);
  });

  group('tracks', () {
    Json video(int n, {String? role}) =>
        makeTrack(id: uuid(n), kind: 'video', name: 'V$n', suggestedRole: role);
    Json audio(int n) => makeTrack(
      id: uuid(n),
      kind: 'audio',
      name: 'A$n',
      suggestedRole: 'audio',
    );

    test('moving stays within the track kind', () {
      final tracks = [video(1), video(2), audio(3), audio(4)];
      moveTrack(tracks, uuid(1), 9);
      expect([for (final t in tracks) t['name']], ['V2', 'V1', 'A3', 'A4']);
      moveTrack(tracks, uuid(4), 0);
      expect([for (final t in tracks) t['name']], ['V2', 'V1', 'A4', 'A3']);
    });

    test('validation refuses broken lists', () {
      expect(validateTracks([audio(1), video(2)], []), contains('above audio'));
      expect(validateTracks([video(1), video(1)], []), contains('Duplicate'));
      expect(
        validateTracks([for (var i = 0; i < 51; i++) video(i)], []),
        contains('Too many'),
      );
      final clip = {'id': uuid(9), 'trackId': uuid(1), 'sourceRole': 'audio'};
      expect(validateTracks([video(1)], [clip]), contains('does not match'));
      expect(validateTracks([], [clip]), contains('missing track'));
    });

    test('a role picks its suggested track, never a locked one', () {
      final tracks = [
        video(1, role: 'camera'),
        video(2, role: 'screen'),
        audio(3),
      ];
      expect(trackForRole(tracks, [], 'screen')!['id'], uuid(2));
      expect(trackForRole(tracks, [], 'video'), isNull);
      tracks[1]['locked'] = true;
      expect(trackForRole(tracks, [], 'screen'), isNull);
    });
  });

  group('preset templates', () {
    Json edit([List<Json> tracks = const [], List<Json> clips = const []]) => {
      'layout': clone(layout),
      'tracks': tracks,
      'clips': clips,
    };
    Json clipOn(int n, String trackId, String role, {Json? frame}) =>
        v2Clip(n, 'screen', 0, 1000, 0, frame: frame)
          ..remove('track')
          ..remove('zIndex')
          ..['trackId'] = trackId
          ..['sourceRole'] = role;

    test('every built-in makes valid tracks in an empty project', () {
      for (final entry in builtins().entries) {
        final e = edit();
        applyPresetTemplate(e, entry.value, newId: newId);
        expect(validateTracks(tracksOf(e), []), isNull, reason: entry.key);
        expect((e['layout'] as Json).containsKey('slots'), isFalse);
        expect(e['layout']['width'], entry.value['width']);
      }
      final e = edit();
      applyPresetTemplate(e, layout, newId: newId);
      expect(
        [for (final t in tracksOf(e)) t['name']],
        ['Camera', 'Screen', 'Microphone'],
      );
      expect(tracksOf(e).first['frame'], layout['camera']);
    });

    test('changing preset in an empty project does not pile up tracks', () {
      final e = edit();
      applyPresetTemplate(e, layout, newId: newId);
      applyPresetTemplate(e, builtins()['Screen Only']!, newId: newId);
      expect(
        [for (final t in tracksOf(e)) t['name']],
        ['Screen', 'Microphone'],
      );
    });

    test('three video slots, saved and applied again', () {
      final e = edit([
        for (var i = 1; i <= 3; i++)
          makeTrack(
            id: uuid(i),
            kind: 'video',
            name: 'Video $i',
            frame: layer(i * 10.0, 0, 100, 100),
          ),
      ]);
      final preset = presetFromEdit(e);
      final other = edit();
      applyPresetTemplate(other, preset, newId: newId);
      expect([for (final t in tracksOf(other)) t['frame']['x']], [10, 20, 30]);
    });

    test('applied over clips it only adds tracks and frames', () {
      final own = layer(5, 5, 50, 50);
      final tracks = [
        makeTrack(
          id: uuid(1),
          kind: 'video',
          name: 'B-roll',
          suggestedRole: 'video',
        ),
        makeTrack(
          id: uuid(2),
          kind: 'video',
          name: 'Me',
          suggestedRole: 'camera',
        ),
      ];
      final clips = [
        clipOn(10, uuid(1), 'video'),
        clipOn(11, uuid(2), 'camera', frame: own),
      ];
      final e = edit(tracks, [for (final c in clips) clone(c)]);
      final reels = builtins()['Mobile Reels / Shorts (9:16)']!;
      applyPresetTemplate(e, reels, newId: newId);
      expect(e['clips'], clips);
      expect(e['layout']['width'], 1920);
      expect(
        [for (final t in tracksOf(e)) t['name']],
        ['B-roll', 'Me', 'Screen', 'Microphone'],
      );
      expect(
        tracksOf(e)[1]['frame']['width'],
        closeTo(1032 * 1920 / 1080, 0.01),
      );
      expect(tracksOf(e)[0]['frame'], isNull);
      expect(validateTracks(tracksOf(e), clips), isNull);

      applyPresetTemplate(
        e,
        reels,
        newId: newId,
        resetFrames: true,
        changeCanvas: true,
      );
      expect(e['layout']['height'], 1920);
      expect((e['clips'] as List)[1]['layerOverride'], isNull);
      expect(tracksOf(e)[1]['frame']['width'], 1032);
      expect(tracksOf(e), hasLength(4));
    });
  });
}
