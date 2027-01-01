import 'package:material_ui/material_ui.dart';

import '../../generated/recorder.g.dart';
import '../platform/media_widgets.dart';

class Thumbnail extends StatefulWidget {
  const Thumbnail(
    this.api,
    this.id, {
    required super.key,
    this.time = -1,
    this.token = 0,
  });
  final ProjectApi api;
  final String id;
  final int time, token;
  @override
  State<Thumbnail> createState() => _ThumbnailState();
}

class _ThumbnailState extends State<Thumbnail> {
  late final path = loadThumbnail();
  Future<String> loadThumbnail() async {
    final file = await widget.api.thumbnail(
      widget.id,
      widget.time,
      widget.token,
    );
    if (widget.time < 0 && file.isNotEmpty) await evictPlatformImage(file);
    return file;
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<String>(
    future: path,
    builder: (context, snapshot) {
      if (!snapshot.hasData || snapshot.data!.isEmpty) {
        return ColoredBox(
          color: Color(0xff17191e),
          child: Center(
            child: Icon(
              Icons.movie_outlined,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        );
      }
      return platformImage(
        snapshot.data!,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined),
      );
    },
  );
}
