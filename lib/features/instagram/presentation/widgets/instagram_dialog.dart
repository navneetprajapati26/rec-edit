import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/widgets/brand_logo.dart';
import '../../../../core/theme/desktop.dart';
import '../../../../core/widgets/controls.dart';
import '../../../../generated/recorder.g.dart';
import '../../../editor/domain/edit_model.dart';
import '../../../editor/presentation/controllers/editor_controller.dart';
import '../../domain/instagram_rules.dart';
import '../controllers/instagram_controller.dart';

/// Renders the open project and publishes it as a Reel. The account is connected in Settings.
class InstagramDialog extends ConsumerStatefulWidget {
  const InstagramDialog(this.editor, {required this.openSettings, super.key});
  final EditorController editor;

  /// Shows Settings → Instagram above this dialog, which then follows the connection.
  final VoidCallback openSettings;

  @override
  ConsumerState<InstagramDialog> createState() => _InstagramDialogState();
}

class _InstagramDialogState extends ConsumerState<InstagramDialog> {
  EditorController get e => widget.editor;

  late final caption = TextEditingController(
    text: instagramCaption(
      '${e.project['name'] ?? ''}',
      e.projectDescription,
      e.projectTags,
    ),
  );
  bool coverAtPlayhead = false;

  @override
  void dispose() {
    caption.dispose();
    super.dispose();
  }

  /// The whole video with sound, as chosen in the export dialog but within Instagram's limits.
  /// Null when the picture is too wide for it.
  Map<String, dynamic>? get config {
    final chosen = e.exportConfig;
    final height = instagramHeight(
      e.layout['width'],
      e.layout['height'],
      chosen['height'],
    );
    if (height == null) return null;
    return {
      ...chosen,
      'codec': 'H.264',
      'selected': false,
      'omitAudio': false,
      'height': height,
      'fps': (chosen['fps'] as int).clamp(24, 60),
      'mbps': instagramMbps(chosen['mbps'], math.max(1, e.duration)),
    };
  }

  Future<void> publish(Map<String, dynamic> settings) => ref
      .read(instagramProvider.notifier)
      .publish(
        e.id,
        InstagramReel(
          caption: caption.text.trim(),
          coverMs: coverAtPlayhead
              ? e.position.clamp(0, math.max(0, e.duration - 100))
              : 0,
        ),
        ExportOptions(
          height: settings['height'],
          fps: settings['fps'],
          hevc: false,
          mbps: settings['mbps'],
          targetLufs: (settings['targetLufs'] as num?)?.toDouble(),
        ),
        e.flush,
      );

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(instagramProvider);
    final instagram = ref.read(instagramProvider.notifier);
    final colors = Theme.of(context).colorScheme;
    final account = state.account;
    final working = state.work == InstagramWork.publishing;
    final ready = account?.connected == true;
    final settings = config;
    final problem = !ready || working || state.result != null
        ? null
        : settings == null
        ? 'This canvas is too wide for Instagram. Choose another aspect ratio.'
        : instagramProblem(caption.text.trim(), durationMs: e.duration);

    final (heading, content) = switch (state) {
      _ when state.result != null => (
        'Published on Instagram',
        _done(state.result!),
      ),
      _ when working => ('Publishing to Instagram', _progress(state.progress)),
      _ when account == null => (
        'Publish to Instagram',
        [if (state.error == null) const LinearProgressIndicator()],
      ),
      _ when !account.connected => (
        'Connect Instagram first',
        [
          const Text(
            'You do this once, in Settings → Instagram. After that you can '
            'publish from every project.',
          ),
        ],
      ),
      _ => ('Publish to Instagram', _details(account, settings)),
    };

    return PopScope(
      canPop: !working,
      child: AlertDialog(
        title: BrandTitle(Brand.instagram, heading),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ...content,
                for (final text in [?state.error, ?problem]) ...[
                  const SizedBox(height: 12),
                  SelectableText(
                    text,
                    style: TextStyle(color: colors.legible(warn)),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          if (working)
            TextButton(
              // From here Instagram decides, so there is nothing left to cancel.
              onPressed: state.progress?.stage == InstagramStage.publishing
                  ? null
                  : instagram.cancelUpload,
              child: const Text('Cancel'),
            )
          else ...[
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
            if (state.result != null)
              FilledButton(
                onPressed: () => instagram.open(InstagramPage.post),
                child: const Text('Open Instagram'),
              )
            else if (ready)
              FilledButton(
                onPressed: state.busy || problem != null
                    ? null
                    : () => publish(settings!),
                child: const Text('Publish Reel'),
              )
            else if (account != null)
              FilledButton(
                onPressed: widget.openSettings,
                child: const Text('Open Settings'),
              ),
          ],
        ],
      ),
    );
  }

  List<Widget> _details(
    InstagramAccount account,
    Map<String, dynamic>? settings,
  ) {
    final colors = Theme.of(context).colorScheme;
    final muted = TextStyle(fontSize: 12, color: colors.onSurfaceVariant);
    final warning = TextStyle(color: colors.legible(warn));
    final known = ref.watch(instagramPostProvider(e.id)).value;
    final estimate = settings == null ? null : e.exportEstimate(settings);
    return [
      if (known != null) ...[
        Text(
          'This project is already on Instagram. Publishing again makes a '
          'second Reel and keeps the first.',
          style: warning,
        ),
        const SizedBox(height: 14),
      ],
      Text(
        'Everyone who can see ${account.username == null ? 'your account' : '@${account.username}'} '
        'can see the Reel at once. Instagram offers no private upload.',
      ),
      const SizedBox(height: 14),
      TextField(
        controller: caption,
        minLines: 4,
        maxLines: 9,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(
          labelText: 'Caption',
          alignLabelWithHint: true,
          helperText: '${caption.text.trim().length} of $maxInstagramCaption',
        ),
      ),
      const SizedBox(height: 14),
      Text('Cover', style: muted),
      const SizedBox(height: 4),
      choices(coverAtPlayhead, {
        false: 'First picture',
        true: 'Picture at ${timestamp(e.position)}',
      }, (value) => setState(() => coverAtPlayhead = value)),
      const SizedBox(height: 4),
      Text(
        'For another picture, close this and move the playhead to it.',
        style: muted,
      ),
      if (estimate != null) ...[
        const SizedBox(height: 14),
        Text(
          'Video: ${timestamp(estimate['durationMs'])}  ·  '
          '${estimate['widthPx']} × ${estimate['heightPx']}  ·  '
          '≈ ${(estimate['estimatedBytes'] / 1000000).toStringAsFixed(1)} MB',
        ),
        if (estimate['widthPx'] >= estimate['heightPx']) ...[
          const SizedBox(height: 6),
          Text(
            'This video is not upright. Reels are 9:16, so it will look small '
            'on a phone.',
            style: warning,
          ),
        ],
      ],
    ];
  }

  List<Widget> _progress(InstagramProgress? progress) {
    final fraction = math.min(1.0, math.max(0.0, progress?.fraction ?? 0));
    final percent = '  ·  ${(fraction * 100).floor()}%';
    final (text, value) = switch (progress?.stage) {
      InstagramStage.uploading => (
        'Step 2 of 3: sending to Instagram$percent',
        fraction,
      ),
      InstagramStage.processing => (
        'Step 3 of 3: Instagram prepares the video. This can take some minutes.',
        null,
      ),
      InstagramStage.publishing => ('Publishing…', null),
      _ => ('Step 1 of 3: rendering the video$percent', fraction),
    };
    return [
      LinearProgressIndicator(value: value == 0 ? null : value),
      const SizedBox(height: 10),
      Text(text),
      const SizedBox(height: 6),
      const Text('Keep RECedit open until it is done.'),
    ];
  }

  List<Widget> _done(InstagramPost result) => [
    Text(
      result.username == null
          ? 'Your Reel is on Instagram.'
          : 'Your Reel is on @${result.username}.',
    ),
    const SizedBox(height: 8),
    if (result.url case final url?)
      SelectableText(url)
    else
      const Text(
        'Instagram gave no link. Copy it from your profile and add it in the '
        'Project tab.',
      ),
  ];
}
