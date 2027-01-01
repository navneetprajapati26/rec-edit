import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:recedit/features/editor/domain/edit_model.dart';
import 'package:recedit/features/editor/domain/track_model.dart';
import 'package:recedit/features/editor/presentation/controllers/editor_controller.dart';
import 'package:recedit/generated/recorder.g.dart';

class _Api extends ProjectApi {
  @override
  Future<void> saveProject() async {}
  @override
  Future<List<double>> waveform(String id) async => [];
  @override
  Future<void> updateEdit(String id, String editJson, int revision) async {}
  @override
  Future<void> deleteAsset(String projectId, String assetId) async {}
  @override
  Future<void> editorCommand(EditorAction action, double value) async {}
  @override
  Future<String> editorStatus() async => '{}';
}

const _track = '33333333-3333-4333-8333-333333333331';
String _assetId(int n) => '22222222-2222-4222-8222-22222222200$n';
String _clipId(int n) => '44444444-4444-4444-8444-44444444400$n';

Json _asset(int n) => {
  'id': _assetId(n),
  'kind': 'imported_video',
  'label': 'Asset $n',
  'relativeMediaPath': 'Media/Assets/${_assetId(n)}.mov',
  'mediaDurationMs': 10000,
  'width': 1920,
  'height': 1080,
  'fps': 30.0,
  'audioRate': 48000.0,
  'channels': 2,
  'tracks': <String, dynamic>{},
  'createdAt': 1700000000.0,
  'origin': 'imported',
};

Json _clip(int n) => {
  'id': _clipId(n),
  'assetId': _assetId(1),
  'trackId': _track,
  'sourceRole': 'video',
  'sourceStartMs': 0,
  'sourceEndMs': 2000,
  'timelineStartMs': n * 2000,
  'timelineEndMs': n * 2000 + 2000,
  'label': 'Clip $n',
  'groupId': null,
  'muted': false,
  'volume': 1.0,
  'fitMode': 'fit',
  'layerOverride': null,
  'placeholder': false,
};

EditorController _open({int clips = 2}) {
  final e = EditorController(_Api(), {
    'version': 3,
    'id': '11111111-1111-4111-8111-111111111111',
    'name': 'Demo',
    'media': '',
    'duration': 0,
    'flattened': false,
    'width': 1920,
    'height': 1080,
    'fps': 30,
    'channels': 2,
    'assets': [_asset(1), _asset(2)],
    'tracks': [
      makeTrack(id: _track, kind: 'video', name: 'Video')
        ..['frame'] = fullCanvasFrame(builtins()[tutorial]!),
    ],
    'clips': [for (var i = 0; i < clips; i++) _clip(i)],
    'groups': <Json>[],
    'edit': {
      'ranges': <dynamic>[],
      'layout': builtins()[tutorial],
      'volume': 1.0,
      'muted': false,
    },
  });
  addTearDown(e.dispose);
  return e;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('clone matches a JSON round trip', () {
    final source = <String, dynamic>{
      'int': 1,
      'double': 1.0,
      'text': 'é',
      'null': null,
      'pairs': <List<int>>[
        [0, 1],
      ],
      'frame': <String, double>{'x': 2.5},
    };
    final copy = clone(source);
    expect(jsonEncode(copy), jsonEncode(source));
    expect(copy['int'], isA<int>());
    expect(copy['double'], isA<double>());
    expect(copy['pairs'].runtimeType, jsonDecode('[]').runtimeType);
    expect(copy['pairs'][0].runtimeType, jsonDecode('[]').runtimeType);
    expect(copy['frame'].runtimeType, jsonDecode('{}').runtimeType);
    copy['pairs'][0][0] = 'changed';
    copy['frame']['x'] = 'changed';
    expect(source['pairs'][0][0], 0);
    expect(source['frame']['x'], 2.5);
    expect(
      () => clone({'x': double.nan}),
      throwsA(isA<JsonUnsupportedObjectError>()),
    );
    expect(
      () => clone({'x': DateTime(2026)}),
      throwsA(isA<JsonUnsupportedObjectError>()),
    );
  });

  test('reads of an unchanged edit return the same lists', () {
    final e = _open();
    expect(identical(e.clips, e.clips), isTrue);
    expect(identical(e.tracks, e.tracks), isTrue);
    expect(identical(e.assets, e.assets), isTrue);
    expect(identical(e.groups, e.groups), isTrue);
    expect(identical(e.assetFolders, e.assetFolders), isTrue);
    expect(identical(e.visualClips, e.visualClips), isTrue);
    expect(identical(e.assetById(_assetId(1)), e.assets.first), isTrue);
    expect(e.assetById('missing'), isNull);
    expect(jsonEncode(e.clips), jsonEncode(clipsOf(e.edit)));

    final assets = e.assets;
    e.updateClipProps(_clipId(0), (c) => c['label'] = 'New');
    expect(identical(e.assets, assets), isTrue, reason: 'assets did not change');
  });

  test('edit, trim, undo and redo show in the next read', () {
    final e = _open();
    expect(e.duration, 4000);
    e.trimClip(_clipId(1), newTimelineEndMs: 3000);
    expect(e.error, isNull);
    expect(e.clipById(_clipId(1))!['timelineEndMs'], 3000);
    expect(e.duration, 3000);
    e.undo(false);
    expect(e.clipById(_clipId(1))!['timelineEndMs'], 4000);
    expect(e.duration, 4000);
    e.undo(true);
    expect(e.clips.last['timelineEndMs'], 3000);
    expect(e.duration, 3000);
    e.renameTrack(_track, 'Main');
    expect(e.tracks.single['name'], 'Main');
    e.change((state) => state['clips'][0]['label'] = 'Direct');
    expect(e.clips.first['label'], 'Direct');
  });

  test('a deleted asset is gone, also after undo and redo', () async {
    final e = _open();
    e.renameAsset(_assetId(2), 'Renamed');
    e.undo(false);
    expect(e.assetById(_assetId(2))!['label'], 'Asset 2');
    await e.deleteAsset(_assetId(2));
    expect(e.assetById(_assetId(2)), isNull);
    e.undo(true);
    expect(e.assets.map((a) => a['id']), [_assetId(1)]);
    e.undo(false);
    expect(e.assets.map((a) => a['id']), [_assetId(1)]);
  });

  test('a read value cannot change the edit or its history', () {
    final e = _open();
    e.updateClipProps(_clipId(0), (c) => c['label'] = 'New');
    final now = jsonEncode(e.edit);
    final before = jsonEncode(e.history.undoStack.single);

    expect(() => e.clips.first['label'] = 'x', throwsUnsupportedError);
    expect(() => e.clips.clear(), throwsUnsupportedError);
    expect(() => e.tracks.first['frame']['x'] = 9, throwsUnsupportedError);
    expect(() => e.clipById(_clipId(0))!.clear(), throwsUnsupportedError);
    final own = copyItems(e.tracks);
    own.first['frame']['x'] = 9;

    expect(jsonEncode(e.edit), now);
    expect(jsonEncode(e.history.undoStack.single), before);
  });

  test('track and clip commands work on their own copies', () {
    final e = _open();
    e.selectClip(_clipId(0));
    final start = jsonEncode(e.edit);
    e.groupSelectedClips(clipIds: [_clipId(0), _clipId(1)]);
    final copy = e.duplicateTrack(_track);
    expect(e.clips, hasLength(4));
    e.setClipVisibility(_clipId(0), false);
    e.useTrackFrame(_clipId(0));
    e.applyClipFrameToTrackFrame(_clipId(1));
    expect(e.deleteTrack(copy!), isTrue);
    expect(e.deleteTrack(_track), isTrue);
    expect(e.clips, isEmpty);
    expect(e.groups, isEmpty);
    while (e.history.undoStack.isNotEmpty) {
      e.undo(false);
    }
    expect(jsonEncode(e.edit), start);
  });

  test('canvas boxes can be changed when only tracks exist', () {
    final e = _open(clips: 0);
    e.changeLayout((l) => l['color'] = '000000');
    final boxes = e.canvasBoxes;
    boxes['screen']['visible'] = false;
    boxes['camera']['visible'] = false;
    e.addTrack('video');
    e.change((state) => state['tracks'][0]['suggestedRole'] = 'camera');
    e.updateTrack(e.tracks.first['id'] as String, {'locked': true});
    e.change((state) => state['tracks'][0]['frame'] = fullCanvasFrame(e.layout));
    expect(e.canvasBoxes['camera']['visible'], isFalse);
    expect(e.tracks.first['frame']['visible'], isTrue);
  });
}
