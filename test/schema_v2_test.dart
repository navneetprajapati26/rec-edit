import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:recedit/features/editor/domain/edit_model.dart';
import 'package:recedit/features/editor/domain/track_model.dart';

const _projUuid = '10000000-0000-4000-8000-000000000001';
const _assetUuid1 = '20000000-0000-4000-8000-000000000001';
const _assetUuid2 = '20000000-0000-4000-8000-000000000002';
const _clipUuid1 = '30000000-0000-4000-8000-000000000001';
const _clipUuid2 = '30000000-0000-4000-8000-000000000002';
const _clipUuid3 = '30000000-0000-4000-8000-000000000003';
const _groupUuid1 = '40000000-0000-4000-8000-000000000001';
const _vcUuid1 = '50000000-0000-4000-8000-000000000001';
const _vcUuid2 = '50000000-0000-4000-8000-000000000002';

String _uuidFromIndex(String prefix, int index) =>
    '$prefix-0000-4000-8000-${index.toString().padLeft(12, '0')}';

Json _baseV1Project({
  int version = 1,
  bool flattened = false,
  String? recordingMode,
  List<List<int>>? ranges,
  List<Json>? visualClips,
  Map<String, int>? trackIDs,
  Map<String, double>? trackOffsets,
  int channels = 1,
  int duration = 10000,
  double volume = 0.8,
  bool muted = false,
}) => {
  'version': version,
  'id': _projUuid,
  'name': 'Demo Tutorial',
  'created': 1700000000.0,
  'modified': 1700000100.0,
  'duration': duration,
  'editedDuration': duration,
  'media': 'Media/sources.mov',
  'flattened': flattened,
  'status': 'ready',
  'width': 1920,
  'height': 1080,
  'fps': 30.0,
  'audioRate': channels > 0 ? 48000.0 : 0.0,
  'channels': channels,
  'trackOffsets': trackOffsets ?? {'screen': 0.0, 'camera': 0.02, 'audio': 0.0},
  'trackIDs': trackIDs ?? {'screen': 1, 'camera': 2, 'audio': 3},
  'thumbnail': 'thumbnail.jpg',
  'recordingMode': ?recordingMode,
  'initialLayout': builtins()[tutorial],
  'edit': {
    'layout': builtins()[tutorial],
    'ranges': ranges ?? [[0, duration]],
    'volume': volume,
    'muted': muted,
    'visualClips': ?visualClips,
  },
};

Json _asset({
  String id = _assetUuid1,
  String kind = 'imported_video',
  String label = 'Sample Asset',
  String? relativeMediaPath = 'Media/Assets/$_assetUuid1.mp4',
  int mediaDurationMs = 5000,
  int width = 1920,
  int height = 1080,
  double fps = 30.0,
  double audioRate = 48000.0,
  int channels = 1,
  Map<String, Json>? tracks,
  double createdAt = 1700000000.0,
  String origin = 'imported',
  Json? metadata,
}) => {
  'id': id,
  'kind': kind,
  'label': label,
  'relativeMediaPath': relativeMediaPath,
  'mediaDurationMs': mediaDurationMs,
  'width': width,
  'height': height,
  'fps': fps,
  'audioRate': audioRate,
  'channels': channels,
  'tracks': tracks ?? {},
  'createdAt': createdAt,
  'origin': origin,
  'metadata': ?metadata,
};

Json _clip({
  String id = _clipUuid1,
  String assetId = _assetUuid1,
  String track = 'screen',
  int sourceStartMs = 0,
  int sourceEndMs = 3000,
  int timelineStartMs = 0,
  int timelineEndMs = 3000,
  String? label,
  String? groupId,
  bool muted = false,
  double volume = 1.0,
  String fitMode = 'fit',
  Json? layerOverride,
  bool placeholder = false,
}) => {
  'id': id,
  'assetId': assetId,
  'trackId': _trackIds[track],
  'sourceRole': switch (track) {
    'main' || 'overlay' => 'video',
    _ => track,
  },
  'sourceStartMs': sourceStartMs,
  'sourceEndMs': sourceEndMs,
  'timelineStartMs': timelineStartMs,
  'timelineEndMs': timelineEndMs,
  'label': label,
  'groupId': groupId,
  'muted': muted,
  'volume': volume,
  'fitMode': fitMode,
  'layerOverride': layerOverride,
  'placeholder': placeholder,
};

const _trackIds = {
  'overlay': '70000000-0000-4000-8000-000000000001',
  'camera': '70000000-0000-4000-8000-000000000002',
  'screen': '70000000-0000-4000-8000-000000000003',
  'main': '70000000-0000-4000-8000-000000000004',
  'audio': '70000000-0000-4000-8000-000000000005',
};

final _tracks = [
  for (final e in _trackIds.entries)
    makeTrack(
      id: e.value,
      kind: e.key == 'audio' ? 'audio' : 'video',
      name: e.key,
    ),
];

void main() {
  group('deterministicUuid & path validation', () {
    test('deterministicUuid is stable and RFC-formatted', () {
      final a = deterministicUuid('proj:primary:Media/sources.mov');
      final b = deterministicUuid('proj:primary:Media/sources.mov');
      final c = deterministicUuid('proj:primary:Media/other.mov');
      expect(a, b);
      expect(a, isNot(c));
      expect(
        RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-5[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
        ).hasMatch(a),
        isTrue,
      );
    });

    test('isValidAssetRelativePath enforces Media/ confinement and extensions', () {
      expect(isValidAssetRelativePath('Media/sources.mov'), isTrue);
      expect(isValidAssetRelativePath('Media/Assets/abc.mp4'), isTrue);
      expect(isValidAssetRelativePath('Media/Visuals/xyz.M4V'), isTrue);

      expect(isValidAssetRelativePath(''), isFalse);
      expect(isValidAssetRelativePath('/Media/sources.mov'), isFalse);
      expect(isValidAssetRelativePath('Media/../secret.mp4'), isFalse);
      expect(isValidAssetRelativePath(r'Media\Assets\a.mp4'), isFalse);
      expect(isValidAssetRelativePath('Media/Assets/a.mkv'), isFalse);
      expect(isValidAssetRelativePath('Media/Assets/a'), isFalse);
      expect(isValidAssetRelativePath('Media//a.mp4'), isFalse);
      expect(isValidAssetRelativePath('Other/a.mp4'), isFalse);
      expect(isValidAssetRelativePath('Media/.mp4'), isFalse);
    });
  });

  group('v0/v1 -> v2 migration', () {
    test('migrates v0 screen_camera project losslessly', () {
      final v0 = _baseV1Project(version: 0);
      v0.remove('thumbnail');
      final v2 = migrateProjectToV2(v0);
      expect(validateProject(migrateProjectToV3(v0)), isNull);
      expect(v2['version'], 2);
      expect(v2['thumbnail'], 'thumbnail.jpg');

      final assets = assetsOf(v2);
      final clips = clipsOf(v2);
      final groups = groupsOf(v2);
      expect(assets, hasLength(1));
      expect(assets.first['kind'], 'screen_camera');
      expect(assets.first['origin'], 'recorded');
      expect(assets.first['relativeMediaPath'], 'Media/sources.mov');
      expect(clips, hasLength(3));
      expect(clips.map((c) => c['track']).toSet(), {'screen', 'camera', 'audio'});
      expect(groups, hasLength(1));
      expect(groups.first['clipIds'], hasLength(3));
      expect(timelineDurationOf(clips), 10000);
      expect(v2['editedDuration'], 10000);
      // Audio preserves edit volume while video-only layers are muted.
      final audioClip = clips.firstWhere((c) => c['track'] == 'audio');
      final screenClip = clips.firstWhere((c) => c['track'] == 'screen');
      expect(audioClip['volume'], 0.8);
      expect(audioClip['muted'], isFalse);
      expect(screenClip['muted'], isTrue);
      expect(screenClip['volume'], 0.0);
    });

    test('migrating to v3 turns lanes into tracks and keeps media fields', () {
      final v1 = _baseV1Project();
      final v3 = migrateProjectToV3(v1);
      expect(v3['version'], 3);
      expect(v3['media'], v1['media']);
      expect(tracksOf(v3).map((t) => t['name']), ['Camera', 'Screen', 'Audio']);
      expect(
        clipsOf(v3).map((c) => c['sourceRole']).toSet(),
        {'screen', 'camera', 'audio'},
      );
      expect(migrateProjectToV3(v3), v3);
    });

    test('migrates v1 camera_only project with multiple ranges', () {
      final v1 = _baseV1Project(
        recordingMode: 'camera_only',
        trackIDs: {'camera': 2, 'audio': 3},
        trackOffsets: {'camera': 0.0, 'audio': 0.0},
        ranges: [
          [1000, 3000],
          [5000, 8000],
        ],
      );
      final v2 = migrateProjectToV2(v1);
      expect(validateProject(migrateProjectToV3(v1)), isNull);
      expect(assetsOf(v2).first['kind'], 'camera_only');

      final clips = clipsOf(v2);
      expect(clips, hasLength(4)); // 2 ranges * (camera + audio)
      expect(groupsOf(v2), hasLength(2));
      expect(timelineDurationOf(clips), 5000);
      expect(v2['editedDuration'], 5000);

      final cameraClips = clips.where((c) => c['track'] == 'camera').toList();
      expect(cameraClips[0]['sourceStartMs'], 1000);
      expect(cameraClips[0]['sourceEndMs'], 3000);
      expect(cameraClips[0]['timelineStartMs'], 0);
      expect(cameraClips[0]['timelineEndMs'], 2000);
      expect(cameraClips[1]['sourceStartMs'], 5000);
      expect(cameraClips[1]['sourceEndMs'], 8000);
      expect(cameraClips[1]['timelineStartMs'], 2000);
      expect(cameraClips[1]['timelineEndMs'], 5000);
    });

    test('migrates v1 flattened project without groups', () {
      final v1 = _baseV1Project(
        flattened: true,
        trackIDs: {'screen': 1, 'audio': 2},
        ranges: [
          [0, 4000],
        ],
        volume: 0.6,
        muted: true,
      );
      final v2 = migrateProjectToV2(v1);
      expect(validateProject(migrateProjectToV3(v1)), isNull);
      expect(assetsOf(v2).first['kind'], 'flattened_legacy');
      final clips = clipsOf(v2);
      expect(clips, hasLength(1));
      expect(clips.first['track'], 'main');
      expect(clips.first['groupId'], isNull);
      expect(clips.first['volume'], 0.6);
      expect(clips.first['muted'], isTrue);
      expect(groupsOf(v2), isEmpty);
    });

    test('migrates v1 project with visualClips across retained ranges', () {
      final v1 = _baseV1Project(
        ranges: [
          [0, 3000],
          [5000, 9000],
        ],
        visualClips: [
          {
            'id': _vcUuid1,
            'label': 'AI Diagram',
            'relativeMediaPath': 'Media/Visuals/$_vcUuid1.mp4',
            'mediaDurationMs': 5000,
            'sourceStartMs': 0,
            'sourceEndMs': 5000,
            'timelineStartMs': 2000,
            'timelineEndMs': 7000,
            'muted': true,
            'volume': 0.0,
            'fitMode': 'fill',
            'origin': 'ai_generated',
            'prompt': 'Show architecture',
            'transcriptRef': 'seg-1',
          },
          {
            'id': _vcUuid2,
            'label': 'Imported Cut',
            'relativeMediaPath': 'Media/Visuals/$_vcUuid2.mov',
            'mediaDurationMs': 2000,
            'sourceStartMs': 100,
            'sourceEndMs': 1100,
            'timelineStartMs': 7500,
            'timelineEndMs': 8500,
            'muted': false,
            'volume': 0.5,
            'fitMode': 'fit',
            'origin': 'imported',
          },
        ],
      );
      final v2 = migrateProjectToV2(v1);
      expect(validateProject(migrateProjectToV3(v1)), isNull);

      final assets = assetsOf(v2);
      expect(assets, hasLength(3));
      final aiAsset = assets.firstWhere((a) => a['id'] == _vcUuid1);
      expect(aiAsset['kind'], 'ai_video');
      expect(aiAsset['metadata']['prompt'], 'Show architecture');
      expect(aiAsset['metadata']['transcriptRef'], 'seg-1');

      final overlays = clipsOf(v2)
          .where((c) => c['track'] == 'overlay')
          .toList();
      // First visual spans [2000, 7000], overlapping [0, 3000] -> [2000, 3000] (edited 2000..3000)
      // and [5000, 9000] -> [5000, 7000] (edited 3000..5000).
      // Second visual spans [7500, 8500] -> edited 5500..6500.
      expect(overlays, hasLength(3));
      expect(overlays[0]['sourceStartMs'], 0);
      expect(overlays[0]['sourceEndMs'], 1000);
      expect(overlays[0]['timelineStartMs'], 2000);
      expect(overlays[0]['timelineEndMs'], 3000);

      expect(overlays[1]['sourceStartMs'], 3000);
      expect(overlays[1]['sourceEndMs'], 5000);
      expect(overlays[1]['timelineStartMs'], 3000);
      expect(overlays[1]['timelineEndMs'], 5000);

      expect(overlays[2]['sourceStartMs'], 100);
      expect(overlays[2]['sourceEndMs'], 1100);
      expect(overlays[2]['timelineStartMs'], 5500);
      expect(overlays[2]['timelineEndMs'], 6500);
      expect(overlays[2]['volume'], 0.5);
      expect(overlays[2]['muted'], isFalse);
    });

    test('rejects unsupported schema version', () {
      expect(
        () => migrateProjectToV3(_baseV1Project(version: 4)),
        throwsFormatException,
      );
      expect(
        () => migrateProjectToV3(_baseV1Project(version: -1)),
        throwsFormatException,
      );
    });

    test('supports empty v3 project', () {
      final empty = {
        'version': 3,
        'id': _projUuid,
        'name': 'Empty Multi-Clip',
        'duration': 0,
        'editedDuration': 0,
        'media': '',
        'assets': <Json>[],
        'tracks': <Json>[],
        'clips': <Json>[],
        'groups': <Json>[],
      };
      expect(validateProject(empty), isNull);
      expect(validateProject({...empty, 'version': 2}), contains('version 3'));
      final bare = {...empty}..remove('tracks')..remove('groups');
      expect(validateProject(migrateProjectToV3(bare)), isNull);
      expect(migrateProjectToV3(bare)['assetFolders'], isEmpty);
      expect(timelineDurationOf(clipsOf(empty)), 0);
    });
  });

  group('validateState parity rules', () {
    test('accepts valid cross-track overlap and touching same-track clips', () {
      final assets = [
        _asset(id: _assetUuid1),
        _asset(
          id: _assetUuid2,
          kind: 'ai_placeholder',
          origin: 'placeholder',
          relativeMediaPath: null,
          mediaDurationMs: 4000,
        ),
      ];
      final clips = [
        _clip(
          id: _clipUuid1,
          assetId: _assetUuid1,
          track: 'screen',
          timelineStartMs: 0,
          timelineEndMs: 3000,
        ),
        _clip(
          id: _clipUuid2,
          assetId: _assetUuid1,
          track: 'screen',
          timelineStartMs: 3000, // touching previous end
          timelineEndMs: 5000,
          sourceStartMs: 0,
          sourceEndMs: 2000,
        ),
        _clip(
          id: _clipUuid3,
          assetId: _assetUuid2,
          track: 'overlay',
          timelineStartMs: 1000, // cross-track overlap allowed
          timelineEndMs: 4000,
          sourceStartMs: 0,
          sourceEndMs: 3000,
          placeholder: true,
        ),
      ];
      expect(
        validateState(tracks: _tracks, assets: assets, clips: clips, groups: []),
        isNull,
      );
      expect(hasSameTrackOverlap(clips), isFalse);
    });

    test('accepts image asset kind with png/jpg/jpeg/webp extensions', () {
      for (final ext in ['png', 'jpg', 'jpeg', 'webp']) {
        final imageAsset = _asset(
          id: _assetUuid1,
          kind: 'image',
          origin: 'imported',
          relativeMediaPath: 'Media/Assets/$_assetUuid1.$ext',
          mediaDurationMs: 300000,
          channels: 0,
          tracks: {},
        );
        expect(
          validateState(
            tracks: _tracks,
            assets: [imageAsset],
            clips: [
              _clip(
                id: _clipUuid1,
                assetId: _assetUuid1,
                track: 'main',
                sourceStartMs: 0,
                sourceEndMs: 5000,
                timelineStartMs: 0,
                timelineEndMs: 5000,
              ),
            ],
            groups: [],
          ),
          isNull,
          reason: 'Should allow .$ext image asset',
        );
      }
    });

    test('rejects same-track overlap', () {
      final assets = [_asset(id: _assetUuid1)];
      final clips = [
        _clip(id: _clipUuid1, track: 'screen', timelineStartMs: 0, timelineEndMs: 3000),
        _clip(id: _clipUuid2, track: 'screen', timelineStartMs: 2500, timelineEndMs: 4500),
      ];
      expect(hasSameTrackOverlap(clips), isTrue);
      expect(
        validateState(tracks: _tracks, assets: assets, clips: clips, groups: []),
        'Overlapping clips on track "screen" are not allowed.',
      );
    });

    test('rejects removed v2 fields and clips on a wrong or missing track', () {
      String? check(Json clip) => validateState(
        assets: [_asset()],
        tracks: _tracks,
        clips: [clip],
        groups: [],
      );
      expect(check(_clip()), isNull);
      expect(check(_clip()..['zIndex'] = 0), contains('"zIndex"'));
      expect(check(_clip()..['track'] = 'screen'), contains('"track"'));
      expect(check(_clip()..['trackId'] = _clipUuid3), contains('missing track'));
      expect(check(_clip()..['sourceRole'] = 'audio'), contains('track kind'));
    });

    test('rejects duplicate asset, clip, and group IDs (case-insensitive)', () {
      expect(
        validateState(
          tracks: _tracks,
          assets: [
            _asset(id: _assetUuid1.toLowerCase()),
            _asset(id: _assetUuid1.toUpperCase()),
          ],
          clips: [],
          groups: [],
        ),
        contains('Duplicate asset id'),
      );
      expect(
        validateState(
          tracks: _tracks,
          assets: [_asset()],
          clips: [
            _clip(id: _clipUuid1.toLowerCase(), timelineStartMs: 0, timelineEndMs: 1000),
            _clip(id: _clipUuid1.toUpperCase(), timelineStartMs: 1000, timelineEndMs: 2000),
          ],
          groups: [],
        ),
        contains('Duplicate clip id'),
      );
      expect(
        validateState(
          tracks: _tracks,
          assets: [_asset()],
          clips: [
            _clip(id: _clipUuid1, groupId: _groupUuid1),
          ],
          groups: [
            {
              'id': _groupUuid1.toLowerCase(),
              'name': 'G1',
              'clipIds': [_clipUuid1],
              'createdAt': 1.0,
            },
            {
              'id': _groupUuid1.toUpperCase(),
              'name': 'G2',
              'clipIds': [_clipUuid1],
              'createdAt': 1.0,
            },
          ],
        ),
        contains('Duplicate group id'),
      );
    });

    test('rejects dangling assetId, groupId, and clipIds', () {
      expect(
        validateState(
          tracks: _tracks,
          assets: [],
          clips: [_clip(assetId: _assetUuid1)],
          groups: [],
        ),
        contains('missing asset'),
      );
      expect(
        validateState(
          tracks: _tracks,
          assets: [_asset()],
          clips: [_clip(groupId: _groupUuid1)],
          groups: [],
        ),
        contains('missing group'),
      );
      expect(
        validateState(
          tracks: _tracks,
          assets: [_asset()],
          clips: [_clip(id: _clipUuid1, groupId: null)],
          groups: [
            {
              'id': _groupUuid1,
              'name': 'Group',
              'clipIds': [_clipUuid2],
              'createdAt': 1.0,
            },
          ],
        ),
        contains('missing clip'),
      );
      expect(
        validateState(
          tracks: _tracks,
          assets: [_asset()],
          clips: [_clip(id: _clipUuid1, groupId: null)],
          groups: [
            {
              'id': _groupUuid1,
              'name': 'Group',
              'clipIds': [_clipUuid1],
              'createdAt': 1.0,
            },
          ],
        ),
        contains('does not share groupId'),
      );
    });

    test('rejects empty/duplicate group clipIds and invalid color hex', () {
      expect(
        validateState(
          tracks: _tracks,
          assets: [_asset()],
          clips: [],
          groups: [
            {'id': _groupUuid1, 'name': 'Empty', 'clipIds': [], 'createdAt': 1.0},
          ],
        ),
        contains('at least one clip'),
      );
      expect(
        validateState(
          tracks: _tracks,
          assets: [_asset()],
          clips: [_clip(id: _clipUuid1, groupId: _groupUuid1)],
          groups: [
            {
              'id': _groupUuid1,
              'name': 'Dup',
              'clipIds': [_clipUuid1, _clipUuid1.toUpperCase()],
              'createdAt': 1.0,
            },
          ],
        ),
        contains('Duplicate clipId'),
      );
      expect(
        validateState(
          tracks: _tracks,
          assets: [_asset()],
          clips: [_clip(id: _clipUuid1, groupId: _groupUuid1)],
          groups: [
            {
              'id': _groupUuid1,
              'name': 'BadColor',
              'clipIds': [_clipUuid1],
              'color': 'not-a-hex',
              'createdAt': 1.0,
            },
          ],
        ),
        contains('color hex'),
      );
    });

    test('rejects placeholder/non-placeholder relativeMediaPath mismatch and path traversal', () {
      expect(
        validateState(
          tracks: _tracks,
          assets: [
            _asset(
              kind: 'ai_placeholder',
              origin: 'placeholder',
              relativeMediaPath: 'Media/Assets/$_assetUuid1.mp4',
            ),
          ],
          clips: [],
          groups: [],
        ),
        isNotNull,
      );
      expect(
        validateState(
          tracks: _tracks,
          assets: [_asset(kind: 'imported_video', relativeMediaPath: null)],
          clips: [],
          groups: [],
        ),
        isNotNull,
      );
      for (final badPath in [
        'Media/Assets/../escape.mp4',
        r'Media\Assets\win.mp4',
        '/absolute/path.mp4',
        'Media/Assets/wrong.avi',
      ]) {
        expect(
          validateState(
            tracks: _tracks,
            assets: [_asset(relativeMediaPath: badPath)],
            clips: [],
            groups: [],
          ),
          isNotNull,
          reason: 'Should reject $badPath',
        );
      }
    });

    test('rejects negative times, inverted ranges, timeline > source, and NaN/Inf', () {
      final asset = _asset(mediaDurationMs: 5000);
      expect(
        validateState(
          tracks: _tracks,
          assets: [_asset(mediaDurationMs: 0)],
          clips: [],
          groups: [],
        ),
        isNotNull,
      );
      expect(
        validateState(
          tracks: _tracks,
          assets: [_asset(fps: double.nan)],
          clips: [],
          groups: [],
        ),
        isNotNull,
      );
      expect(
        validateState(
          tracks: _tracks,
          assets: [_asset(fps: double.infinity)],
          clips: [],
          groups: [],
        ),
        isNotNull,
      );
      expect(
        validateState(
          tracks: _tracks,
          assets: [asset],
          clips: [_clip(sourceStartMs: -1)],
          groups: [],
        ),
        isNotNull,
      );
      expect(
        validateState(
          tracks: _tracks,
          assets: [asset],
          clips: [_clip(sourceStartMs: 2000, sourceEndMs: 2000)],
          groups: [],
        ),
        isNotNull,
      );
      expect(
        validateState(
          tracks: _tracks,
          assets: [asset],
          clips: [_clip(sourceStartMs: 0, sourceEndMs: 6000)],
          groups: [],
        ),
        isNotNull,
      );
      expect(
        validateState(
          tracks: _tracks,
          assets: [asset],
          clips: [_clip(timelineStartMs: -5, timelineEndMs: 1000)],
          groups: [],
        ),
        isNotNull,
      );
      expect(
        validateState(
          tracks: _tracks,
          assets: [asset],
          clips: [
            _clip(
              sourceStartMs: 0,
              sourceEndMs: 1000,
              timelineStartMs: 0,
              timelineEndMs: 1500,
            ),
          ],
          groups: [],
        ),
        isNotNull,
      );
      expect(
        validateState(
          tracks: _tracks,
          assets: [asset],
          clips: [_clip(volume: double.nan)],
          groups: [],
        ),
        isNotNull,
      );
      expect(
        validateState(
          tracks: _tracks,
          assets: [asset],
          clips: [_clip(volume: 1.1)],
          groups: [],
        ),
        isNotNull,
      );
    });

    test('rejects >200 assets and >500 clips', () {
      final tooManyAssets = [
        for (var i = 0; i <= maxAssets; i++)
          _asset(
            id: _uuidFromIndex('20000000', i),
            relativeMediaPath: 'Media/Assets/${_uuidFromIndex('20000000', i)}.mp4',
          ),
      ];
      expect(
        validateState(tracks: _tracks, assets: tooManyAssets, clips: [], groups: []),
        contains('Too many assets'),
      );

      final singleAsset = [_asset(id: _assetUuid1, mediaDurationMs: 100000)];
      final tooManyClips = [
        for (var i = 0; i <= maxClips; i++)
          _clip(
            id: _uuidFromIndex('30000000', i),
            assetId: _assetUuid1,
            sourceStartMs: 0,
            sourceEndMs: 100,
            timelineStartMs: i * 100,
            timelineEndMs: (i + 1) * 100,
          ),
      ];
      expect(
        validateState(tracks: _tracks, assets: singleAsset, clips: tooManyClips, groups: []),
        contains('Too many timeline clips'),
      );
    });

    test('enforces UTF-8 byte caps on labels, prompts, and refs', () {
      final emoji501 = '😀' * 126; // 504 UTF-8 bytes
      expect(utf8.encode(emoji501).length, greaterThan(maxLabelBytes));
      expect(
        validateState(
          tracks: _tracks,
          assets: [_asset(label: emoji501)],
          clips: [],
          groups: [],
        ),
        isNotNull,
      );
      expect(
        validateState(
          tracks: _tracks,
          assets: [
            _asset(metadata: {'prompt': 'p' * (maxPromptBytes + 1)}),
          ],
          clips: [],
          groups: [],
        ),
        isNotNull,
      );
      expect(
        validateState(
          tracks: _tracks,
          assets: [
            _asset(metadata: {'transcriptRef': 't' * (maxRefBytes + 1)}),
          ],
          clips: [],
          groups: [],
        ),
        isNotNull,
      );
      expect(
        validateState(
          tracks: _tracks,
          assets: [
            _asset(metadata: {'scriptBeatRef': 's' * (maxRefBytes + 1)}),
          ],
          clips: [],
          groups: [],
        ),
        isNotNull,
      );
    });

    test('rejects invalid layerOverride', () {
      final badLayer = {
        'x': 0.0,
        'y': 0.0,
        'width': 0.0, // must be >= 1
        'height': 100.0,
      };
      expect(
        validateState(
          tracks: _tracks,
          assets: [_asset()],
          clips: [_clip(layerOverride: badLayer)],
          groups: [],
        ),
        contains('layerOverride'),
      );

      final badCrop = {
        'x': 0.0,
        'y': 0.0,
        'width': 100.0,
        'height': 100.0,
        'crop': [0.6, 0.0, 0.5, 0.0], // x + w >= 1
      };
      expect(
        validateState(
          tracks: _tracks,
          assets: [_asset()],
          clips: [_clip(layerOverride: badCrop)],
          groups: [],
        ),
        contains('layerOverride'),
      );
    });
  });

  group('timeline helper functions', () {
    test('resolveNonOverlappingStart finds preferred spot, gap, or end', () {
      final clips = [
        _clip(id: _clipUuid1, track: 'screen', timelineStartMs: 0, timelineEndMs: 2000),
        _clip(id: _clipUuid2, track: 'screen', timelineStartMs: 4000, timelineEndMs: 6000),
      ];
      // Fits inside gap [2000, 4000].
      expect(resolveNonOverlappingStart(clips, _trackIds['screen']!, 1500, 1500), 2000);
      expect(resolveNonOverlappingStart(clips, _trackIds['screen']!, 2200, 1500), 2200);
      // Too big for gap [2000, 4000] -> pushed to end (6000).
      expect(resolveNonOverlappingStart(clips, _trackIds['screen']!, 1000, 2500), 6000);
      // Different track is unaffected.
      expect(resolveNonOverlappingStart(clips, _trackIds['overlay']!, 500, 1000), 500);
    });

    test('clipUsedCount', () {
      final clips = [
        _clip(id: _clipUuid1, assetId: _assetUuid1.toLowerCase(), track: 'overlay'),
        _clip(id: _clipUuid2, assetId: _assetUuid1.toUpperCase(), track: 'overlay'),
        _clip(id: _clipUuid3, assetId: _assetUuid2),
      ];
      expect(clipUsedCount(clips, _assetUuid1), 2);
      expect(clipUsedCount(clips, _assetUuid2), 1);
      expect(clipUsedCount(clips, _vcUuid1), 0);
    });
  });
}
