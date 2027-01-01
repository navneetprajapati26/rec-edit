import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/widgets/brand_logo.dart';
import '../../../../core/platform/media_widgets.dart';
import '../../../../core/theme/desktop.dart';
import '../../../editor/presentation/controllers/editor_controller.dart';
import '../../domain/youtube_rules.dart';
import '../controllers/youtube_controller.dart';

/// The picture made for this project, as YouTube will show it.
class ProjectPicture extends StatefulWidget {
  const ProjectPicture(this.editor, {super.key});
  final EditorController editor;

  @override
  State<ProjectPicture> createState() => _ProjectPictureState();
}

class _ProjectPictureState extends State<ProjectPicture> {
  late final path = widget.editor.getCustomThumbnailFilePath().catchError(
    (_) => null,
  );

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(8),
    child: AspectRatio(
      aspectRatio: 16 / 9,
      child: ColoredBox(
        color: Colors.black,
        child: FutureBuilder(
          future: path,
          builder: (_, snapshot) => switch (snapshot.data) {
            final file? when file.isNotEmpty => platformImage(
              file,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) =>
                  const Icon(Icons.broken_image_outlined),
            ),
            _ => const SizedBox.expand(),
          },
        ),
      ),
    ),
  );
}

/// Gives a video that is already on YouTube the thumbnail of this project.
class YouTubeThumbnailDialog extends ConsumerStatefulWidget {
  const YouTubeThumbnailDialog(
    this.editor, {
    required this.openSettings,
    super.key,
  });
  final EditorController editor;
  final VoidCallback openSettings;

  @override
  ConsumerState<YouTubeThumbnailDialog> createState() =>
      _YouTubeThumbnailDialogState();
}

class _YouTubeThumbnailDialogState
    extends ConsumerState<YouTubeThumbnailDialog> {
  final link = TextEditingController();

  @override
  void initState() {
    super.initState();
    ref.listenManual(youTubeLinkProvider(widget.editor.id), (_, next) {
      final known = next.value;
      if (known != null && link.text.isEmpty) {
        link.text = youTubeUrl(known.videoId);
      }
    }, fireImmediately: true);
  }

  @override
  void dispose() {
    link.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(youTubeProvider);
    final youTube = ref.read(youTubeProvider.notifier);
    final colors = Theme.of(context).colorScheme;
    final sending = state.work == YouTubeWork.thumbnail;
    final done = state.thumbnailSent;
    final connected = state.account?.connected == true;

    return PopScope(
      canPop: !sending,
      child: AlertDialog(
        title: BrandTitle(
          Brand.youTube,
          done ? 'Thumbnail updated' : 'Use this thumbnail on YouTube',
        ),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ProjectPicture(widget.editor),
                const SizedBox(height: 14),
                if (done)
                  const Text(
                    'YouTube may need some minutes before everyone sees it.',
                  )
                else if (state.account != null && !connected)
                  const Text('Connect YouTube first, in Settings → YouTube.')
                else ...[
                  TextField(
                    controller: link,
                    enabled: !sending,
                    decoration: const InputDecoration(
                      labelText: 'Link of your video',
                      hintText: 'https://www.youtube.com/watch?v=…',
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'This replaces the thumbnail that the video has now.',
                    style: TextStyle(
                      fontSize: 12,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
                if (sending) ...[
                  const SizedBox(height: 12),
                  const LinearProgressIndicator(),
                ],
                if (state.error case final text?) ...[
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
          TextButton(
            onPressed: sending
                ? youTube.cancelUpload
                : () => Navigator.pop(context),
            child: Text(sending ? 'Cancel' : 'Close'),
          ),
          if (!done && state.account != null && !connected)
            FilledButton(
              onPressed: widget.openSettings,
              child: const Text('Open Settings'),
            )
          else if (!done)
            ListenableBuilder(
              listenable: link,
              builder: (_, _) {
                final id = youTubeVideoId(link.text);
                return FilledButton(
                  onPressed: id == null || !connected || state.busy
                      ? null
                      : () => youTube.sendThumbnail(widget.editor.id, id),
                  child: const Text('Update thumbnail'),
                );
              },
            ),
        ],
      ),
    );
  }
}
