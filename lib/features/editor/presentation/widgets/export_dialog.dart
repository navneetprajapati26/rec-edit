import 'dart:async';
import 'dart:math';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../../../core/platform/capabilities.dart';
import '../../../../core/platform/media_widgets.dart';
import '../../../../core/theme/desktop.dart';
import '../../../../core/widgets/controls.dart';
import '../../../../core/workspace/workspace.dart';
import '../../../../generated/recorder.g.dart';
import '../../domain/edit_model.dart';
import '../controllers/editor_controller.dart';

class ExportDialog extends StatefulWidget {
  const ExportDialog(
    this.editor,
    this.workspace,
    this.texture, {
    super.key,
    this.capabilities,
  });
  final EditorController editor;
  final Workspace workspace;
  final int texture;
  final PlatformCapabilities? capabilities;
  @override
  State<ExportDialog> createState() => _ExportDialogState();
}

class _ExportDialogState extends State<ExportDialog> {
  EditorController get e => widget.editor;
  late int height = e.exportConfig['height'];
  late String codec = e.exportConfig['codec'];
  late String quality = 'Custom';
  late int fps = e.exportConfig['fps'], custom = e.exportConfig['mbps'];
  late bool selected = e.exportConfig['selected'],
      omit = e.exportConfig['omitAudio'];
  late String name = e.exportConfig['filename'];
  late num? lufs = e.exportConfig['targetLufs'] as num?;
  late bool toFolder = e.exportConfig['toExportFolder'] == true;

  /// The approved export folder, while it can be used.
  MediaFolderInfo? folder;
  bool get saveInFolder => toFolder && folder != null;

  @override
  void initState() {
    super.initState();
    unawaited(_loadFolder());
  }

  Future<void> _loadFolder() async {
    if (widget.capabilities?.supportsMediaFolders != true) return;
    try {
      final info = await e.api.mediaFolder(MediaFolder.exports);
      if (mounted && info?.available == true) setState(() => folder = info);
    } catch (_) {
      // Without the folder, the export asks where to save as usual.
    }
  }

  Json get config => {
    'filename': name,
    'fps': fps,
    'height': height,
    'codec': codec,
    'mbps': bitrate,
    'selected': selected,
    'omitAudio': omit,
    'targetLufs': lufs,
    'toExportFolder': toFolder,
  };
  @override
  void dispose() {
    e.exportConfig = config;
    super.dispose();
  }

  final clock = Stopwatch();
  bool busy = false;
  String? result, error;
  int get bitrate => quality == 'Custom'
      ? custom
      : ((quality == 'High' ? 14 : 8) * pow(height / 1080, 1.65)).round();
  Future<Json> _metadata() async => jsonDecode(await e.api.exportMetadata());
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
      e.exportConfig = config;
      result = await e.render({...config, 'toExportFolder': saveInFolder});
      e.exportStatus = result == null
          ? {'state': 'cancelled'}
          : {'state': 'completed', ...await _metadata()};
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
        title: Row(
          children: [
            Icon(
              result == null
                  ? Icons.ios_share_rounded
                  : Icons.check_circle_rounded,
              color: result == null
                  ? accent
                  : Theme.of(context).colorScheme.legible(success),
              size: 22,
            ),
            const SizedBox(width: 10),
            Text(result == null ? 'Export video' : 'Export complete'),
          ],
        ),
        content: SizedBox(
          width: 720,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ClipRRect(
                  borderRadius: cardRadius,
                  child: Container(
                    height: 220,
                    decoration: BoxDecoration(
                      color: Theme.of(context)
                          .colorScheme
                          .surfaceContainerLowest,
                      border: Border.all(
                        color: Theme.of(context).colorScheme.outlineVariant,
                      ),
                      borderRadius: cardRadius,
                    ),
                    child: Center(
                      child: AspectRatio(
                        aspectRatio: e.layout['width'] / e.layout['height'],
                        child: platformPreviewSurface(
                          textureId: widget.texture,
                          surfaceKind: 'editor',
                          layout: e.layout,
                        ),
                      ),
                    ),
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
                  const PanelBar('Output   /   MP4'),
                  ListTile(
                    title: Text(
                      'Source   ${e.project["width"]} × ${e.project["height"]}    ·    ${e.project["fps"]} fps    ·    ${timestamp(e.project["duration"], precise: true)}',
                    ),
                    subtitle: Text(
                      'Edited    ${timestamp(e.duration, precise: true)}    ·    ${saveInFolder ? 'Saves in ${folder!.name}' : 'Choose location in macOS Save panel'}',
                    ),
                    trailing: OutlinedButton(
                      onPressed: () => setState(() {
                        height = 1080;
                        fps = 30;
                        codec = 'H.264';
                        quality = 'High';
                        omit = false;
                      }),
                      child: const Text('YouTube 1080p'),
                    ),
                  ),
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
                    if (fps != source && fps != 30) fps: '$fps fps',
                    if (source != 30) source: '$source fps · source',
                  }, (v) => fps = v),
                  option('Quality', quality, {
                    for (final k in ['Standard', 'High', 'Custom']) k: k,
                  }, (v) => quality = v),
                  if (quality == 'Custom')
                    Slider(
                      value: custom.toDouble(),
                      min: 1,
                      max: 200,
                      divisions: 199,
                      onChanged: (v) => setState(() => custom = v.round()),
                    ),
                  if (e.markIn != null || e.markOut != null)
                    SwitchListTile(
                      title: Text(
                        'Only marked range    ${timestamp(e.markIn ?? 0, precise: true)} – ${timestamp(e.markOut ?? e.duration, precise: true)}',
                      ),
                      value: selected,
                      onChanged: (v) => setState(() => selected = v),
                    ),
                  if (e.project['channels'] > 0)
                    SwitchListTile(
                      title: const Text(
                        'Include audio   ·   AAC 48 kHz   ·   192 kbps',
                      ),
                      value: !omit,
                      onChanged: (v) => setState(() => omit = !v),
                    ),
                  if (widget.capabilities?.supportsLoudness == true && !omit)
                    CheckboxListTile(
                      title: const Text(
                        'Even out loudness (-14 LUFS, for YouTube)',
                      ),
                      value: lufs != null,
                      onChanged: (v) =>
                          setState(() => lufs = v == true ? -14 : null),
                    ),
                  if (folder != null)
                    CheckboxListTile(
                      title: Text('Save in ${folder!.name} without asking'),
                      value: toFolder,
                      onChanged: (v) => setState(() => toFolder = v == true),
                    ),
                  Text(
                    '$w × $h   ·   $bitrate Mbps   ·   ≈ ${(e.exportEstimate(config)['estimatedBytes'] / 1000000).toStringAsFixed(1)} MB',
                  ),
                  if (e.tracks.any(
                    (t) => t['solo'] == true || t['hidden'] == true,
                  ))
                    const Text(
                      'Soloed or hidden tracks affect this export.',
                      style: TextStyle(color: Colors.orangeAccent),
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
                child: Text(
                  saveInFolder ? 'Export' : 'Choose destination & export…',
                ),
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
