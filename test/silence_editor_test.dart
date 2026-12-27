import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recedit/features/library/workspace.dart';
import 'package:recedit/features/editor/editor_screen.dart';
import 'package:recedit/features/editor/edit_model.dart';
import 'package:recedit/features/mcp/integration.dart';
import 'package:recedit/generated/recorder.g.dart';

class _Fake extends ProjectApi {
  int saved = 0;
  String? preview;
  @override
  Future<String?> importVisualClip(String projectId) async => null;

  @override
  Future<String> beginVisualUpload(
    String projectId,
    String mimeType,
    int expectedBytes,
    String? label,
  ) async => throw UnsupportedError('Staged visual upload is unavailable in tests.');

  @override
  Future<int> appendVisualChunk(
    String uploadId,
    int offset,
    Uint8List chunk,
  ) async => throw UnsupportedError('Staged visual upload is unavailable in tests.');

  @override
  Future<String> commitVisualUpload(
    String uploadId,
    String origin,
    String? prompt,
    String? transcriptRef,
  ) async => throw UnsupportedError('Staged visual upload is unavailable in tests.');

  @override
  Future<void> abortVisualUpload(String uploadId) async {}

  @override
  Future<void> saveProject() async {}
  @override
  Future<void> previewRanges(String id, String? editJson) async {
    preview = editJson;
  }

  @override
  Future<String> editorStatus() async => '{}';
  @override
  Future<List<double>> waveform(String id) async => [];
  @override
  Future<String> thumbnail(String id, int timeMs, int generation) async =>
      throw StateError('No image');
  @override
  Future<void> updateEdit(String id, String editJson, int revision) async {
    saved++;
  }

  @override
  Future<void> updateScript(String id, String scriptText) async {}

  @override
  Future<SpeechResult> analyzeSpeech(SpeechRequest request) async =>
      SpeechResult(
        available: false,
        locale: request.locale ?? 'en-US',
        segments: const [],
        reason: 'On-device speech recognition is unavailable in tests.',
      );

  @override
  Future<double> speechProgress(String operation) async => 0.0;

  @override
  Future<void> cancelSpeech(String operation) async {}

  @override
  Future<String> speechAvailability() async =>
      '{"available":false,"supportsOnDevice":false,"authorizationStatus":"unsupported","reason":"On-device speech recognition is unavailable in tests."}';

  @override
  Future<List<QuietSection>> analyzeAudio(AudioRequest request) async {
    expect(request.spans.last.start, 4000);
    expect(request.minimum, 2000);
    return [
      QuietSection(
        start: 4200,
        end: 6700,
        duration: 2500,
        dbfs: -66,
        cutStart: 4450,
        cutEnd: 6500,
      ),
    ];
  }
}

void main() {
  testWidgets(
    'MCP and Flutter share a reversible preview and approval-gated history',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = _Fake();
      final container = ProviderContainer(
        overrides: [workspaceProvider.overrideWith((_) => Workspace(api))],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: EditorScreen({
              'texture': 1,
              'project': {
                'id': 'p',
                'name': 'Tutorial',
                'flattened': false,
                'fps': 30,
                'duration': 7000,
                'channels': 2,
                'edit': {
                  'ranges': [
                    [0, 1000],
                    [4000, 7000],
                  ],
                  'layout': builtins()[tutorial],
                  'volume': 1.0,
                  'muted': false,
                },
              },
            }),
          ),
        ),
      );
      final m = container.read(integrationProvider);
      expect(m.running, false);
      await expectLater(
        m.invoke('test', 'get_project_details', {'projectId': 'unknown'}),
        throwsFormatException,
      );
      Future<Json> call(String tool, [Json? args]) =>
          m.invoke('test', tool, {'projectId': 'p', ...?args});
      final start = await call('suggest_silence_cuts', {'minimum': 2000});
      await tester.pump();
      final status = await call('get_operation_status', {
        'operationId': start['operationId'],
      });
      expect(status['state'], 'completed');
      final p = status['result']['proposal'];
      expect(p['cuts'][0]['edited'], [1450, 3500]);
      final args = {'proposalId': p['proposalId']};
      await call('preview_edits', args);
      await tester.pump();
      expect(api.preview, isNotNull);
      expect(m.editor!.duration, 1950);
      expect(api.saved, 0);
      await expectLater(call('apply_edits', args), throwsFormatException);
      m.allowed.add(4);
      final approval = call('apply_edits', args);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Approve'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await approval;
      expect(api.preview, isNull);
      expect(api.saved, 1);
      await expectLater(call('apply_edits', args), throwsFormatException);
      m.automatic = true;
      await call('undo_edit');
      expect(m.editor!.duration, 4000);
      await call('redo_edit');
      expect(m.editor!.duration, 1950);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
