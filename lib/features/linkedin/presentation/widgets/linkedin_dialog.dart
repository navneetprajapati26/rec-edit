import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/widgets/brand_logo.dart';
import '../../../../core/theme/desktop.dart';
import '../../../../core/widgets/controls.dart';
import '../../../../generated/recorder.g.dart';
import '../../../editor/domain/edit_model.dart';
import '../../../editor/presentation/controllers/editor_controller.dart';
import '../../domain/linkedin_rules.dart';
import '../controllers/linkedin_controller.dart';

/// Renders the open project and posts it on the user's own profile. The account is connected in Settings.
class LinkedInDialog extends ConsumerStatefulWidget {
  const LinkedInDialog(this.editor, {required this.openSettings, super.key});
  final EditorController editor;

  /// Shows Settings → LinkedIn above this dialog, which then follows the connection.
  final VoidCallback openSettings;

  @override
  ConsumerState<LinkedInDialog> createState() => _LinkedInDialogState();
}

class _LinkedInDialogState extends ConsumerState<LinkedInDialog> {
  EditorController get e => widget.editor;

  late final title = TextEditingController(text: '${e.project['name'] ?? ''}');
  late final text = TextEditingController(
    text: linkedInText(
      '${e.project['name'] ?? ''}',
      e.projectDescription,
      e.projectTags,
    ),
  );
  LinkedInAudience audience = LinkedInAudience.anyone;

  @override
  void dispose() {
    title.dispose();
    text.dispose();
    super.dispose();
  }

  /// The whole video with sound, as chosen in the export dialog but within LinkedIn's limits.
  /// Null when the picture is too wide for it.
  Map<String, dynamic>? get config {
    final chosen = e.exportConfig;
    final height = linkedInHeight(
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
      'fps': (chosen['fps'] as int).clamp(10, 60),
      'mbps': linkedInMbps(chosen['mbps'], math.max(1, e.duration)),
    };
  }

  Future<void> publish(Map<String, dynamic> settings) => ref
      .read(linkedInProvider.notifier)
      .publish(
        e.id,
        LinkedInDraft(
          title: title.text.trim(),
          text: text.text.trim(),
          audience: audience,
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
    final state = ref.watch(linkedInProvider);
    final linkedIn = ref.read(linkedInProvider.notifier);
    final colors = Theme.of(context).colorScheme;
    final account = state.account;
    final working = state.work == LinkedInWork.publishing;
    final ready = account?.connected == true;
    final settings = config;
    final problem = !ready || working || state.result != null
        ? null
        : settings == null
        ? 'LinkedIn does not take this shape. Choose another aspect ratio.'
        : linkedInProblem(text.text.trim(), durationMs: e.duration);

    final (heading, content) = switch (state) {
      _ when state.result != null => (
        'Posted on LinkedIn',
        _done(state.result!),
      ),
      _ when working => ('Posting to LinkedIn', _progress(state.progress)),
      _ when account == null => (
        'Post to LinkedIn',
        [if (state.error == null) const LinearProgressIndicator()],
      ),
      _ when !account.connected => (
        'Connect LinkedIn first',
        [
          const Text(
            'You do this once, in Settings → LinkedIn. After that you can '
            'post from every project.',
          ),
        ],
      ),
      _ => ('Post to LinkedIn', _details(account, settings)),
    };

    return PopScope(
      canPop: !working,
      child: AlertDialog(
        title: BrandTitle(Brand.linkedIn, heading),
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
              // From here LinkedIn decides, so there is nothing left to cancel.
              onPressed: state.progress?.stage == LinkedInStage.publishing
                  ? null
                  : linkedIn.cancelUpload,
              child: const Text('Cancel'),
            )
          else ...[
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
            if (state.result != null)
              FilledButton(
                onPressed: () => linkedIn.open(LinkedInPage.post),
                child: const Text('Open LinkedIn'),
              )
            else if (ready)
              FilledButton(
                onPressed: state.busy || problem != null
                    ? null
                    : () => publish(settings!),
                child: const Text('Post now'),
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
    LinkedInAccount account,
    Map<String, dynamic>? settings,
  ) {
    final colors = Theme.of(context).colorScheme;
    final muted = TextStyle(fontSize: 12, color: colors.onSurfaceVariant);
    final warning = TextStyle(color: colors.legible(warn));
    final known = ref.watch(linkedInPostProvider(e.id)).value;
    final estimate = settings == null ? null : e.exportEstimate(settings);
    return [
      if (known != null) ...[
        Text(
          'This project is already on LinkedIn. Posting again makes a second '
          'post and keeps the first.',
          style: warning,
        ),
        const SizedBox(height: 14),
      ],
      Text(
        'The post appears at once on ${account.name == null ? 'your profile' : 'the profile of ${account.name}'}. '
        'LinkedIn offers no drafts to apps.',
      ),
      const SizedBox(height: 14),
      TextField(
        controller: title,
        maxLength: 200,
        decoration: const InputDecoration(
          labelText: 'Title on the video',
          counterText: '',
        ),
      ),
      const SizedBox(height: 14),
      TextField(
        controller: text,
        minLines: 4,
        maxLines: 9,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(
          labelText: 'Text',
          alignLabelWithHint: true,
          helperText: '${text.text.trim().length} of $maxLinkedInText',
        ),
      ),
      const SizedBox(height: 14),
      Text('Who can see it', style: muted),
      const SizedBox(height: 4),
      choices(audience, {
        LinkedInAudience.anyone: 'Anyone',
        LinkedInAudience.connections: 'My connections only',
      }, (value) => setState(() => audience = value)),
      if (estimate != null) ...[
        const SizedBox(height: 14),
        Text(
          'Video: ${timestamp(estimate['durationMs'])}  ·  '
          '${estimate['widthPx']} × ${estimate['heightPx']}  ·  '
          '≈ ${(estimate['estimatedBytes'] / 1000000).toStringAsFixed(1)} MB',
        ),
        const SizedBox(height: 6),
        Text(
          "The project's own thumbnail goes along, if it has one.",
          style: muted,
        ),
      ],
    ];
  }

  List<Widget> _progress(LinkedInProgress? progress) {
    final fraction = math.min(1.0, math.max(0.0, progress?.fraction ?? 0));
    final percent = '  ·  ${(fraction * 100).floor()}%';
    final (text, value) = switch (progress?.stage) {
      LinkedInStage.uploading => (
        'Step 2 of 3: sending to LinkedIn$percent',
        fraction,
      ),
      LinkedInStage.processing => (
        'Step 3 of 3: LinkedIn prepares the video. This can take some minutes.',
        null,
      ),
      LinkedInStage.publishing => ('Posting…', null),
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

  List<Widget> _done(LinkedInPost result) => [
    const Text('Your video is on your LinkedIn profile.'),
    const SizedBox(height: 8),
    if (result.url case final url?)
      SelectableText(url)
    else
      const Text(
        'LinkedIn gave no link. Copy it from your profile and add it in the '
        'Project tab.',
      ),
    if (result.thumbnailProblem case final problem?) ...[
      const SizedBox(height: 12),
      SelectableText(
        'The thumbnail is missing: $problem',
        style: TextStyle(color: Theme.of(context).colorScheme.legible(warn)),
      ),
    ],
  ];
}
