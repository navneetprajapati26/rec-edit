import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../generated/recorder.g.dart';
import '../library/workspace.dart';
import 'edit_model.dart';
import 'editor_controller.dart';

class ExportDialog extends StatefulWidget {
  const ExportDialog(this.editor, this.workspace, this.texture, {super.key});
  final EditorController editor;
  final Workspace workspace;
  final int texture;
  @override
  State<ExportDialog> createState() => _ExportDialogState();
}

class _ExportDialogState extends State<ExportDialog> {
  EditorController get e => widget.editor;
  late int height = widget.workspace.prefs['height'] ?? 1080;
  late String codec = widget.workspace.prefs['codec'] ?? 'H.264';
  late String quality = widget.workspace.prefs['quality'] ?? 'High';
  int fps = 30, custom = 14;
  late String name = e.project['name'].toString().replaceAll(
    RegExp(r'[:/]'),
    '-',
  );
  final clock = Stopwatch();
  bool busy = false;
  String? result, error;
  int get bitrate => quality == 'Custom'
      ? custom
      : ((quality == 'High' ? 14 : 8) * pow(height / 1080, 1.65)).round();
  Future<void> export() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await e.flush();
      clock
        ..reset()
        ..start();
      result = await e.api.exportMovie(
        ExportOptions(
          height: height,
          fps: fps,
          hevc: codec == 'HEVC',
          mbps: bitrate,
        ),
        name,
      );
    } catch (ex) {
      error = ex.toString();
    } finally {
      clock.stop();
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final source = (e.project['fps'] as num).round().clamp(1, 120);
    final double scale =
        height / min(e.layout['width'] as num, e.layout['height'] as num);
    final w = ((e.layout['width'] * scale / 2).round() * 2) as int;
    final h = ((e.layout['height'] * scale / 2).round() * 2) as int;
    Widget option<T>(
      String label,
      T selected,
      Map<T, String> items,
      ValueChanged<T> change,
    ) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          SizedBox(width: 124, child: Text(label)),
          Expanded(
            child: choices(
              selected,
              items,
              (value) => setState(() => change(value)),
            ),
          ),
        ],
      ),
    );
    return PopScope(
      canPop: !busy,
      child: AlertDialog(
        title: Text(result == null ? 'Export MP4' : 'Export complete'),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  height: 150,
                  child: AspectRatio(
                    aspectRatio: e.layout['width'] / e.layout['height'],
                    child: Texture(textureId: widget.texture),
                  ),
                ),
                const SizedBox(height: 16),
                if (result != null)
                  SelectableText(result!)
                else if (busy)
                  ListenableBuilder(
                    listenable: e,
                    builder: (_, _) {
                      final progress = e.progress;
                      return Column(
                        children: [
                          LinearProgressIndicator(value: progress),
                          const SizedBox(height: 8),
                          Text(
                            '${(progress * 100).floor()}%   ·   ${timestamp(clock.elapsedMilliseconds)} elapsed',
                          ),
                          if (progress > .06)
                            Text(
                              'About ${timestamp((clock.elapsedMilliseconds * (1 - progress) / progress).round())} remaining',
                            ),
                        ],
                      );
                    },
                  )
                else ...[
                  TextFormField(
                    initialValue: name,
                    onChanged: (v) => name = v,
                    decoration: const InputDecoration(labelText: 'Filename'),
                  ),
                  option('Resolution', height, resolutions, (v) => height = v),
                  option('Codec', codec, {
                    'H.264': 'H.264',
                    'HEVC': 'HEVC',
                  }, (v) => codec = v),
                  option('Frame rate', fps, {
                    30: '30 fps',
                    if (source != 30) source: '$source fps · source',
                  }, (v) => fps = v),
                  option('Quality', quality, {
                    for (final k in ['Standard', 'High', 'Custom']) k: k,
                  }, (v) => quality = v),
                  if (quality == 'Custom')
                    Slider(
                      value: custom.toDouble(),
                      min: 1,
                      max: 120,
                      divisions: 119,
                      onChanged: (v) => setState(() => custom = v.round()),
                    ),
                  Text(
                    '$w × $h   ·   $bitrate Mbps   ·   ≈ ${((bitrate + .192) * e.duration / 8000).toStringAsFixed(1)} MB',
                  ),
                  if (w > e.project['width'] || h > e.project['height'])
                    const Text(
                      'Output exceeds source dimensions. Upscaling may soften details.',
                      style: TextStyle(color: Colors.orangeAccent),
                    ),
                  if (error != null)
                    SelectableText(
                      error!,
                      style: const TextStyle(color: Colors.orangeAccent),
                    ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          if (busy)
            TextButton(
              onPressed: e.api.cancelExport,
              child: const Text('Cancel export'),
            )
          else ...[
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
            if (result == null)
              FilledButton(
                onPressed: export,
                child: const Text('Choose destination & export…'),
              )
            else ...[
              TextButton(
                onPressed: () => e.command(EditorAction.revealExport),
                child: const Text('Reveal in Finder'),
              ),
              FilledButton(
                onPressed: () => e.command(EditorAction.openExport),
                child: const Text('Open video'),
              ),
            ],
          ],
        ],
      ),
    );
  }
}
