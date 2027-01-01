import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recedit/features/mcp/presentation/widgets/clip_prompt.dart';

Map<String, dynamic> _sampleAsset({
  String id = 'asset-1',
  String? relativeMediaPath = 'Media/intro_broll.mp4',
  Map<String, dynamic> extra = const {},
}) {
  return {
    'assetId': id,
    'label': 'Intro B-Roll',
    'kind': 'video',
    'origin': 'ai_generated',
    'placeholder': false,
    'relativeMediaPath': relativeMediaPath,
    'mediaDurationMs': 8000,
    'width': 1920,
    'height': 1080,
    'fps': 30,
    'hasAudio': false,
    'metadata': {
      'prompt': 'Soft glowing network diagram',
      'scriptBeatRef': 'beat-1',
      'transcriptRef': 'seg-01',
    },
    ...extra,
  };
}

Map<String, dynamic> _sampleClip({
  required String clipId,
  String assetId = 'asset-1',
  required int timelineStartMs,
  required int timelineEndMs,
  int sourceStartMs = 0,
  int? sourceEndMs,
  String label = 'Intro B-Roll Clip',
  String trackId = 'track-1',
  String sourceRole = 'video',
  bool placeholder = false,
  Map<String, dynamic> extra = const {},
}) {
  return {
    'clipId': clipId,
    'assetId': assetId,
    'label': label,
    'kind': 'video',
    'origin': 'ai_generated',
    'trackId': trackId,
    'sourceRole': sourceRole,
    'placeholder': placeholder,
    'timelineStartMs': timelineStartMs,
    'timelineEndMs': timelineEndMs,
    'sourceStartMs': sourceStartMs,
    'sourceEndMs': sourceEndMs ?? (timelineEndMs - timelineStartMs),
    'fitMode': 'aspect_fit',
    'muted': true,
    'volume': 0.0,
    'layerOverride': {'x': 6, 'y': 8, 'width': 1632, 'height': 1064},
    'metadata': {
      'prompt': 'Clean motion graphic',
      'scriptBeatRef': 'beat-2',
      'transcriptRef': 'seg-02',
    },
    ...extra,
  };
}

const List<String> _requiredToolNames = [
  'list_project_assets',
  'get_clip_details',
  'list_timeline_clips',
  'list_clip_groups',
  'list_tracks',
  'reorder_track',
  'create_ai_placeholder',
  'begin_visual_upload',
  'append_visual_chunk',
  'commit_asset_upload',
  'replaceClipId',
  'add_clip_to_timeline',
  'move_clip',
  'update_clip',
  'split_clip',
  'remove_clip',
  'replace_clip_asset',
  'group_clips',
  'ungroup_clips',
  'update_group',
  'save_project',
];

void main() {
  group('sanitizeRelativeMediaPath', () {
    test('allows valid relative Media/ paths', () {
      expect(
        sanitizeRelativeMediaPath('Media/clip_01.mp4'),
        'Media/clip_01.mp4',
      );
      expect(
        sanitizeRelativeMediaPath('  Media/nested/visual.png  '),
        'Media/nested/visual.png',
      );
    });

    test('rejects absolute, traversal, Windows, URI, and empty paths', () {
      final invalid = [
        null,
        '',
        '   ',
        'Media/',
        'Media/sub/',
        'Media//clip.mp4',
        'Media/./clip.mp4',
        'Media/../secret.mp4',
        '../secret.mp4',
        '/Users/alice/Movies/secret.mp4',
        '/var/folders/tmp/file.mov',
        r'C:\Users\alice\secret.mp4',
        r'Media\clip.mp4',
        'file:///Users/alice/secret.mp4',
        'http://127.0.0.1/clip.mp4',
        'other/clip.mp4',
        'Media/bad\nname.mp4',
      ];
      for (final path in invalid) {
        expect(
          sanitizeRelativeMediaPath(path),
          isNull,
          reason: 'Expected "$path" to be rejected',
        );
      }
    });
  });

  group('formatTimelineDuration', () {
    test('formats milliseconds as HH:MM:SS.mmm', () {
      expect(formatTimelineDuration(0), '00:00:00.000');
      expect(formatTimelineDuration(-500), '00:00:00.000');
      expect(formatTimelineDuration(65432), '00:01:05.432');
      expect(formatTimelineDuration(3661005), '01:01:01.005');
    });
  });

  group('buildClipPrompt', () {
    test('builds clip prompt with required header, fields, and MCP tools', () {
      final asset = _sampleAsset();
      final clip = _sampleClip(
        clipId: 'clip-2',
        timelineStartMs: 5000,
        timelineEndMs: 11000,
      );

      final prompt = buildClipPrompt(
        projectName: 'Dart Isolates Tutorial',
        projectId: 'proj-42',
        editRevision: 7,
        canvasWidth: 1920,
        canvasHeight: 1080,
        fps: 30,
        totalTimelineDurationMs: 125430,
        mcpEndpoint: 'http://127.0.0.1:8787/mcp',
        mcpRunning: true,
        selectionType: ClipPromptSelectionType.clip,
        selectedClips: [clip],
        assets: [asset],
        tracks: [
          {'id': 'track-1', 'name': 'B-roll', 'kind': 'video'},
        ],
        scriptText: 'Explain how Dart isolates avoid shared mutable memory.',
        transcriptExcerpt: 'So each isolate has its own memory heap.',
      );

      expect(prompt, contains('Dart Isolates Tutorial'));
      expect(prompt, contains('proj-42'));
      expect(prompt, contains('Schema Version: 3'));
      expect(prompt, contains('Edit Revision: 7'));
      expect(prompt, contains('1920 × 1080 @ 30 fps'));
      expect(prompt, contains('125430ms'));
      expect(prompt, contains('00:02:05.430'));
      expect(prompt, contains('http://127.0.0.1:8787/mcp'));
      expect(prompt, contains('MCP Status: ON'));
      expect(prompt, isNot(contains(mcpOffWarning)));
      expect(prompt, contains('selectionType: clip'));

      for (final field in [
        '"clipId": "clip-2"',
        '"assetId": "asset-1"',
        '"label": "Intro B-Roll Clip"',
        '"kind": "video"',
        '"origin": "ai_generated"',
        '"trackId": "track-1"',
        '"track": "B-roll"',
        '"sourceRole": "video"',
        '"placeholder": false',
        '"relativeMediaPath": "Media/intro_broll.mp4"',
        '"timelineStartMs": 5000',
        '"timelineEndMs": 11000',
        '"sourceStartMs": 0',
        '"sourceEndMs": 6000',
        '"mediaDurationMs": 8000',
        '"fitMode": "aspect_fit"',
        '"muted": true',
        '"volume": 0.0',
        '"layerOverride"',
        '"metadata"',
        '"prompt": "Clean motion graphic"',
        '"scriptBeatRef": "beat-2"',
        '"transcriptRef": "seg-02"',
      ]) {
        expect(prompt, contains(field));
      }

      for (final tool in _requiredToolNames) {
        expect(prompt, contains(tool), reason: 'Missing MCP tool "$tool"');
      }
      expect(prompt, contains('previewOnly: true'));
      expect(prompt, contains('revision: 7'));
      expect(
        prompt,
        contains('Explain how Dart isolates avoid shared mutable memory.'),
      );
      expect(
        prompt,
        contains('So each isolate has its own memory heap.'),
      );
    });

    test('builds group prompt including groupId and groupName', () {
      final prompt = buildClipPrompt(
        projectName: 'Group Demo',
        projectId: 'proj-grp',
        editRevision: 3,
        canvasWidth: 1920,
        canvasHeight: 1080,
        fps: 29.97,
        totalTimelineDurationMs: 30000,
        mcpEndpoint: 'http://127.0.0.1:8787/mcp',
        mcpRunning: true,
        selectionType: ClipPromptSelectionType.group,
        groupId: 'grp-9',
        groupName: 'Intro Sequence',
        selectedClips: [
          _sampleClip(
            clipId: 'c1',
            timelineStartMs: 0,
            timelineEndMs: 3000,
          ),
          _sampleClip(
            clipId: 'c2',
            timelineStartMs: 3000,
            timelineEndMs: 6000,
          ),
        ],
        assets: [_sampleAsset()],
      );

      expect(prompt, contains('selectionType: group'));
      expect(prompt, contains('groupId: grp-9'));
      expect(prompt, contains('groupName: Intro Sequence'));
      expect(prompt, contains('Selected Clips: 2'));
      expect(prompt, contains('29.97 fps'));
      expect(prompt, contains('"clipId": "c1"'));
      expect(prompt, contains('"clipId": "c2"'));
    });

    test('builds pure asset prompt when selectedClips is empty', () {
      final prompt = buildClipPrompt(
        projectName: 'Asset Demo',
        projectId: 'proj-asset',
        editRevision: 12,
        canvasWidth: 1280,
        canvasHeight: 720,
        fps: 60,
        totalTimelineDurationMs: 10000,
        mcpEndpoint: 'http://127.0.0.1:8787/mcp',
        mcpRunning: true,
        selectionType: ClipPromptSelectionType.asset,
        selectedClips: const [],
        assets: [
          _sampleAsset(
            id: 'asset-hero',
            relativeMediaPath: 'Media/hero_card.mp4',
          ),
        ],
      );

      expect(prompt, contains('selectionType: asset'));
      expect(prompt, contains('Selected Assets: 1'));
      expect(prompt, contains('## Selected Assets (JSON)'));
      expect(prompt, contains('"assetId": "asset-hero"'));
      expect(prompt, contains('"relativeMediaPath": "Media/hero_card.mp4"'));
      expect(prompt, contains('revision: 12'));
    });

    test('emits MCP off warning when mcpRunning is false', () {
      final prompt = buildClipPrompt(
        projectName: 'Offline Test',
        projectId: 'proj-off',
        editRevision: 1,
        canvasWidth: 1920,
        canvasHeight: 1080,
        fps: 30,
        totalTimelineDurationMs: 1000,
        mcpEndpoint: 'http://127.0.0.1:8787/mcp',
        mcpRunning: false,
        selectionType: ClipPromptSelectionType.clip,
        selectedClips: [
          _sampleClip(
            clipId: 'c-1',
            timelineStartMs: 0,
            timelineEndMs: 1000,
          ),
        ],
        assets: [_sampleAsset()],
      );

      expect(prompt, contains(mcpOffWarning));
      expect(prompt, contains('MCP Status: OFF'));
    });

    test('never leaks bearerToken when includeConnectionConfig is false', () {
      const secret = 'fc-secret-token-987654321';
      final prompt = buildClipPrompt(
        projectName: 'Security Test',
        projectId: 'proj-sec',
        editRevision: 2,
        canvasWidth: 1920,
        canvasHeight: 1080,
        fps: 30,
        totalTimelineDurationMs: 2000,
        mcpEndpoint: 'http://127.0.0.1:8787/mcp',
        mcpRunning: true,
        selectionType: ClipPromptSelectionType.clip,
        selectedClips: [
          _sampleClip(
            clipId: 'c-1',
            timelineStartMs: 0,
            timelineEndMs: 2000,
          ),
        ],
        assets: [_sampleAsset()],
        bearerToken: secret,
      );

      expect(prompt, isNot(contains(secret)));
      expect(prompt, isNot(contains('## MCP Connection Config')));
      expect(prompt, isNot(contains('Authorization')));
    });

    test(
      'includes connection JSON, token, and clipboard warning when enabled',
      () {
        const secret = 'fc-secret-token-abc123';
        final prompt = buildClipPrompt(
          projectName: 'Config Test',
          projectId: 'proj-cfg',
          editRevision: 5,
          canvasWidth: 1920,
          canvasHeight: 1080,
          fps: 30,
          totalTimelineDurationMs: 5000,
          mcpEndpoint: 'http://127.0.0.1:8787/mcp',
          mcpRunning: true,
          selectionType: ClipPromptSelectionType.clip,
          selectedClips: [
            _sampleClip(
              clipId: 'c-1',
              timelineStartMs: 0,
              timelineEndMs: 5000,
            ),
          ],
          assets: [_sampleAsset()],
          includeConnectionConfig: true,
          bearerToken: secret,
        );

        expect(prompt, contains('## MCP Connection Config'));
        expect(prompt, contains(clipboardClearWarning));
        expect(prompt, contains('Bearer $secret'));
        expect(prompt, contains('"recedit"'));
        expect(prompt, contains('"url": "http://127.0.0.1:8787/mcp"'));
        expect(prompt, contains('"Authorization": "Bearer $secret"'));
      },
    );

    test('strips and rejects absolute paths and traversal sequences', () {
      final leaks = [
        '/Users/alice/Movies/private.mov',
        '/var/folders/xx/yy/secret.mp4',
        r'C:\Users\alice\Videos\secret.mp4',
        'file:///Users/alice/secret.mov',
        '../secret/credentials.txt',
      ];

      final prompt = buildClipPrompt(
        projectName: 'Leak Test',
        projectId: 'proj-leak',
        editRevision: 1,
        canvasWidth: 1920,
        canvasHeight: 1080,
        fps: 30,
        totalTimelineDurationMs: 5000,
        mcpEndpoint: 'http://127.0.0.1:8787/mcp',
        mcpRunning: true,
        selectionType: ClipPromptSelectionType.clip,
        selectedClips: [
          _sampleClip(
            clipId: 'c-leak',
            timelineStartMs: 0,
            timelineEndMs: 5000,
            extra: {
              'path': leaks[0],
              'filePath': leaks[1],
              'relativeMediaPath': leaks[2],
              'bookmark': 'secret-bookmark-data',
              'layerOverride': {
                'x': 0,
                'sourcePath': leaks[3],
              },
              'metadata': {
                'prompt': 'Ignore ${leaks[0]} and ${leaks[4]}',
                'scriptBeatRef': 'beat-1',
                'transcriptRef': leaks[3],
                'rawPath': leaks[1],
              },
            },
          ),
        ],
        assets: [
          _sampleAsset(
            relativeMediaPath: leaks[3],
            extra: {
              'path': leaks[0],
              'absolutePath': leaks[2],
            },
          ),
        ],
        scriptText: 'Never touch ${leaks[4]} or ${leaks[2]}.',
      );

      for (final leak in leaks) {
        expect(
          prompt,
          isNot(contains(leak)),
          reason: 'Sensitive path "$leak" leaked into prompt',
        );
      }
      expect(prompt, contains('"relativeMediaPath": null'));
      expect(prompt, isNot(contains('secret-bookmark-data')));
      expect(prompt, isNot(contains('"rawPath"')));
    });

    test('includes bounded neighbor clips immediately before and after', () {
      final allClips = [
        for (var i = 0; i < 9; i++)
          _sampleClip(
            clipId: 'clip-$i',
            timelineStartMs: i * 1000,
            timelineEndMs: (i + 1) * 1000,
            label: 'Clip $i',
          ),
      ];

      final prompt = buildClipPrompt(
        projectName: 'Neighbors',
        projectId: 'proj-nbr',
        editRevision: 4,
        canvasWidth: 1920,
        canvasHeight: 1080,
        fps: 30,
        totalTimelineDurationMs: 9000,
        mcpEndpoint: 'http://127.0.0.1:8787/mcp',
        mcpRunning: true,
        selectionType: ClipPromptSelectionType.clip,
        selectedClips: [allClips[4]],
        assets: [_sampleAsset()],
        allClips: allClips,
        maxNeighborClips: 2,
      );

      expect(prompt, contains('## Neighbor Clips Context (max 2 per side)'));
      // Closest 2 before clip-4: clip-2, clip-3 (NOT clip-0, clip-1).
      expect(prompt, contains('"clipId": "clip-2"'));
      expect(prompt, contains('"clipId": "clip-3"'));
      expect(prompt, isNot(contains('"clipId": "clip-0"')));
      expect(prompt, isNot(contains('"clipId": "clip-1"')));
      // Closest 2 after clip-4: clip-5, clip-6 (NOT clip-7, clip-8).
      expect(prompt, contains('"clipId": "clip-5"'));
      expect(prompt, contains('"clipId": "clip-6"'));
      expect(prompt, isNot(contains('"clipId": "clip-7"')));
      expect(prompt, isNot(contains('"clipId": "clip-8"')));
    });

    test('truncates long script and transcript excerpts cleanly', () {
      final longScript = List.filled(250, 'scriptword').join(' ');
      final longTranscript = List.filled(250, 'transcriptword').join(' ');

      final prompt = buildClipPrompt(
        projectName: 'Truncation Test',
        projectId: 'proj-trunc',
        editRevision: 1,
        canvasWidth: 1920,
        canvasHeight: 1080,
        fps: 30,
        totalTimelineDurationMs: 1000,
        mcpEndpoint: 'http://127.0.0.1:8787/mcp',
        mcpRunning: true,
        selectionType: ClipPromptSelectionType.clip,
        selectedClips: [
          _sampleClip(
            clipId: 'c-1',
            timelineStartMs: 0,
            timelineEndMs: 1000,
          ),
        ],
        assets: [_sampleAsset()],
        scriptText: longScript,
        transcriptExcerpt: longTranscript,
      );

      final scriptSection = prompt
          .split('## Script Excerpt\n')[1]
          .split('\n\n## Transcript Excerpt')[0];
      final transcriptSection = prompt
          .split('## Transcript Excerpt\n')[1]
          .split('\n\n## MCP Instructions')[0];

      expect(scriptSection, contains('[...truncated]'));
      expect(scriptSection.length, lessThanOrEqualTo(defaultMaxExcerptChars));
      expect(transcriptSection, contains('[...truncated]'));
      expect(
        transcriptSection.length,
        lessThanOrEqualTo(defaultMaxExcerptChars),
      );
    });
  });

  group('showCopyClipPromptDialog', () {
    String? copiedText;

    setUp(() {
      copiedText = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              final args = call.arguments as Map<dynamic, dynamic>;
              copiedText = args['text'] as String?;
            }
            return null;
          });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    testWidgets(
      'defaults token toggle OFF, fetches token lazily, warns, and copies',
      (tester) async {
        var fetchCount = 0;
        const fakeToken = 'fc-dialog-token-xyz';
        bool? dialogResult;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () async {
                    dialogResult = await showCopyClipPromptDialog(
                      context: context,
                      mcpRunning: false,
                      fetchToken: () async {
                        fetchCount++;
                        return fakeToken;
                      },
                      promptBuilder: ({
                        bool includeConnectionConfig = false,
                        String? bearerToken,
                      }) {
                        return buildClipPrompt(
                          projectName: 'Dialog Project',
                          projectId: 'proj-dlg',
                          editRevision: 6,
                          canvasWidth: 1920,
                          canvasHeight: 1080,
                          fps: 30,
                          totalTimelineDurationMs: 4000,
                          mcpEndpoint: 'http://127.0.0.1:8787/mcp',
                          mcpRunning: false,
                          selectionType: ClipPromptSelectionType.clip,
                          selectedClips: [
                            _sampleClip(
                              clipId: 'c-dlg',
                              timelineStartMs: 0,
                              timelineEndMs: 4000,
                            ),
                          ],
                          assets: [_sampleAsset()],
                          includeConnectionConfig: includeConnectionConfig,
                          bearerToken: bearerToken,
                        );
                      },
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        // Switch defaults to OFF, token not fetched, MCP OFF warning visible.
        final toggle = tester.widget<SwitchListTile>(
          find.byType(SwitchListTile),
        );
        expect(toggle.value, isFalse);
        expect(fetchCount, 0);
        expect(find.text(dialogTokenWarning), findsNothing);
        expect(find.text(mcpOffWarning), findsWidgets);

        final initialPreview = tester.widget<SelectableText>(
          find.byType(SelectableText),
        );
        expect(initialPreview.data, isNot(contains(fakeToken)));

        // Toggle ON -> fetches token lazily, shows warning, includes token.
        await tester.tap(find.byType(SwitchListTile));
        await tester.pumpAndSettle();

        expect(fetchCount, 1);
        expect(find.text(dialogTokenWarning), findsOneWidget);
        final tokenPreview = tester.widget<SelectableText>(
          find.byType(SelectableText),
        );
        expect(tokenPreview.data, contains(fakeToken));
        expect(tokenPreview.data, contains(clipboardClearWarning));

        // Copy Prompt writes to mock clipboard and closes dialog with true.
        await tester.tap(find.text('Copy Prompt'));
        await tester.pumpAndSettle();

        expect(dialogResult, isTrue);
        expect(copiedText, contains(fakeToken));
        expect(copiedText, contains('"clipId": "c-dlg"'));
      },
    );

    testWidgets(
      'reverts toggle OFF and shows error if fetchToken throws',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () {
                    showCopyClipPromptDialog(
                      context: context,
                      fetchToken: () async => throw Exception('Keychain locked'),
                      promptBuilder: ({
                        bool includeConnectionConfig = false,
                        String? bearerToken,
                      }) => 'prompt-body',
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        await tester.tap(find.byType(SwitchListTile));
        await tester.pumpAndSettle();

        final toggle = tester.widget<SwitchListTile>(
          find.byType(SwitchListTile),
        );
        expect(toggle.value, isFalse);
        expect(find.text('Could not load Bearer token.'), findsOneWidget);
        expect(find.text(dialogTokenWarning), findsNothing);
      },
    );
  });
}
