import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/widgets/brand_logo.dart';
import '../../../../core/theme/desktop.dart';
import '../../../../core/widgets/controls.dart';
import '../../../../generated/recorder.g.dart';
import '../../../editor/domain/edit_model.dart';
import '../../../editor/presentation/controllers/editor_controller.dart';
import '../../domain/youtube_rules.dart';
import '../controllers/youtube_controller.dart';
import 'youtube_thumbnail_dialog.dart';
import 'youtube_time.dart';

/// Renders and uploads the open project. The account is connected in Settings.
class YouTubeDialog extends ConsumerStatefulWidget {
  const YouTubeDialog(this.editor, {required this.openSettings, super.key});
  final EditorController editor;

  /// Shows Settings → YouTube above this dialog, which then follows the connection.
  final VoidCallback openSettings;

  @override
  ConsumerState<YouTubeDialog> createState() => _YouTubeDialogState();
}

class _YouTubeDialogState extends ConsumerState<YouTubeDialog> {
  EditorController get e => widget.editor;

  /// Nobody else sees the video until the user decides otherwise.
  YouTubeVisibility visibility = YouTubeVisibility.onlyMe;
  bool madeForKids = false;

  /// Tomorrow evening, until the user chooses.
  DateTime publishAt = DateUtils.dateOnly(DateTime.now())
      .add(const Duration(days: 1, hours: 18));

  String get title => '${e.project['name'] ?? ''}'.trim();

  /// The whole video with sound, at the size chosen in the export dialog.
  Map<String, dynamic> get config => {
    ...e.exportConfig,
    'codec': 'H.264',
    'selected': false,
    'omitAudio': false,
  };

  Future<void> upload() {
    final settings = config;
    return ref
        .read(youTubeProvider.notifier)
        .upload(
          e.id,
          YouTubeVideo(
            title: title,
            about: e.projectDescription,
            tags: e.projectTags,
            visibility: visibility,
            publishAtMs: visibility == YouTubeVisibility.scheduled
                ? publishAt.millisecondsSinceEpoch
                : null,
            madeForKids: madeForKids,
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
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(youTubeProvider);
    final youTube = ref.read(youTubeProvider.notifier);
    final colors = Theme.of(context).colorScheme;
    final account = state.account;
    final working = state.work == YouTubeWork.uploading;
    final ready = account?.connected == true;
    final problem = ready
        ? youTubeProblem(
            title,
            e.projectDescription,
            e.projectTags,
            publishAt: visibility == YouTubeVisibility.scheduled
                ? publishAt
                : null,
          )
        : null;

    final (heading, content) = switch (state) {
      _ when state.result != null => (
        'Uploaded to YouTube',
        _done(state.result!),
      ),
      _ when state.work == YouTubeWork.uploading => (
        'Uploading to YouTube',
        _progress(state.progress),
      ),
      _ when account == null => (
        'Upload to YouTube',
        [if (state.error == null) const LinearProgressIndicator()],
      ),
      _ when !account.connected => (
        'Connect YouTube first',
        [
          const Text(
            'You do this once, in Settings → YouTube. After that you can '
            'upload from every project.',
          ),
        ],
      ),
      _ => ('Upload to YouTube', _details(problem)),
    };

    return PopScope(
      canPop: !working,
      child: AlertDialog(
        title: BrandTitle(Brand.youTube, heading),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ...content,
                if (state.error ?? problem case final text?) ...[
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
              onPressed: youTube.cancelUpload,
              child: const Text('Cancel'),
            )
          else ...[
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
            if (state.result != null)
              FilledButton(
                onPressed: () => youTube.open(YouTubePage.video),
                child: const Text('Open on YouTube'),
              )
            else if (ready)
              FilledButton(
                onPressed: state.busy || problem != null ? null : upload,
                child: const Text('Upload'),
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

  List<Widget> _details(String? problem) {
    final colors = Theme.of(context).colorScheme;
    final estimate = e.exportEstimate(config);
    final about = e.projectDescription.trim();
    final tags = e.projectTags;
    Widget line(String name, String value, {int lines = 1}) => Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 96,
            child: Text(name, style: TextStyle(color: colors.onSurfaceVariant)),
          ),
          Expanded(
            child: Text(
              value,
              maxLines: lines,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
    final known = ref.watch(youTubeLinkProvider(e.id)).value;
    return [
      if (known != null) ...[
        Text(
          '${known.visibility == YouTubeVisibility.scheduled ? 'This project is already uploaded and scheduled.' : 'This project is already on YouTube.'} '
          'Another upload makes a second video and keeps the first.',
          style: TextStyle(color: colors.legible(warn)),
        ),
        const SizedBox(height: 4),
        SelectableText(
          youTubeUrl(known.videoId),
          style: const TextStyle(fontSize: 12),
        ),
        const SizedBox(height: 14),
      ],
      line('Title', title.isEmpty ? '—' : title, lines: 2),
      line('Description', about.isEmpty ? '—' : about, lines: 4),
      line('Tags', tags.isEmpty ? '—' : tags.join(', '), lines: 3),
      if (e.hasCustomThumbnail)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 96,
                child: Text(
                  'Thumbnail',
                  style: TextStyle(color: colors.onSurfaceVariant),
                ),
              ),
              SizedBox(width: 160, child: ProjectPicture(e)),
            ],
          ),
        )
      else
        line('Thumbnail', 'YouTube picks one from the video'),
      line(
        'Video',
        '${timestamp(estimate['durationMs'])}  ·  '
            '${estimate['widthPx']} × ${estimate['heightPx']}  ·  '
            '≈ ${(estimate['estimatedBytes'] / 1000000).toStringAsFixed(1)} MB',
      ),
      Row(
        children: [
          SizedBox(
            width: 96,
            child: Text(
              'Visibility',
              style: TextStyle(color: colors.onSurfaceVariant),
            ),
          ),
          Expanded(
            child: choices(
              visibility,
              youTubeVisibilities,
              (value) => setState(() => visibility = value),
            ),
          ),
        ],
      ),
      if (visibility == YouTubeVisibility.scheduled) ...[
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.only(left: 96),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              OutlinedButton.icon(
                onPressed: () async {
                  final time = await askPublishTime(context, publishAt);
                  if (time != null && mounted) {
                    setState(() => publishAt = time);
                  }
                },
                icon: const Icon(Icons.schedule_rounded, size: 16),
                label: Text(
                  youTubeTime(context, publishAt.millisecondsSinceEpoch),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'This Mac’s time. The video is private until then, and YouTube '
                'publishes it even when RECedit is closed.',
                style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ],
      CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('This video is made for kids'),
        value: madeForKids,
        onChanged: (value) => setState(() => madeForKids = value == true),
      ),
      Text(
        'Change the title, description and tags in the Project panel.',
        style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
      ),
    ];
  }

  List<Widget> _progress(YouTubeProgress? progress) {
    final sending = progress?.stage == YouTubeStage.uploading;
    final fraction = math.min(1.0, math.max(0.0, progress?.fraction ?? 0));
    return [
      LinearProgressIndicator(value: fraction == 0 ? null : fraction),
      const SizedBox(height: 10),
      Text(
        '${sending ? 'Step 2 of 2: sending to YouTube' : 'Step 1 of 2: rendering the video'}'
        '  ·  ${(fraction * 100).floor()}%',
      ),
      const SizedBox(height: 6),
      const Text('Keep RECedit open until it is done.'),
    ];
  }

  List<Widget> _done(YouTubeUpload result) {
    final saved = result.visibility;
    return [
      Text(
        result.channel == null
            ? 'Your video is on YouTube.'
            : 'Your video is on the channel ${result.channel}.',
      ),
      const SizedBox(height: 8),
      SelectableText(youTubeUrl(result.videoId)),
      const SizedBox(height: 8),
      if (result.publishAtMs case final time?)
        Text('Private now. Public from ${youTubeTime(context, time)}.')
      else if (saved != null)
        Text('Visibility: ${youTubeVisibilities[saved]}'),
      if (saved != null && saved != visibility)
        const Text(
          'YouTube changed the visibility. Check it in YouTube Studio.',
        ),
      const SizedBox(height: 8),
      if (result.thumbnail) const Text('The thumbnail was sent too.'),
      if (result.thumbnailProblem case final problem?)
        Text(
          'The thumbnail was not set. $problem',
          style: TextStyle(color: Theme.of(context).colorScheme.legible(warn)),
        ),
      if (result.thumbnail || result.thumbnailProblem != null)
        const SizedBox(height: 8),
      const Text('YouTube may need some minutes before it can be played.'),
    ];
  }
}
