import 'dart:convert';
import 'dart:js_interop';

import 'package:material_ui/material_ui.dart';

@JS('framecast.attachPreview')
external void _attachPreview(JSObject element, String kind);

Widget platformImage(
  String path, {
  BoxFit fit = BoxFit.cover,
  int? cacheWidth,
  Widget Function(BuildContext, Object, StackTrace?)? errorBuilder,
}) {
  if (path.startsWith('data:')) {
    final comma = path.indexOf(',');
    if (comma > 0) {
      try {
        final bytes = base64Decode(path.substring(comma + 1));
        return Image.memory(
          bytes,
          fit: fit,
          cacheWidth: cacheWidth,
          gaplessPlayback: true,
          errorBuilder: errorBuilder,
        );
      } catch (_) {
        return const Icon(Icons.broken_image_outlined);
      }
    }
  }
  return Image.network(
    path,
    fit: fit,
    cacheWidth: cacheWidth,
    gaplessPlayback: true,
    errorBuilder: errorBuilder,
  );
}

Future<void> evictPlatformImage(String path) async {
  // Web thumbnails use unique data/object URLs managed by the browser backend.
}

Widget platformPreviewSurface({
  required int? textureId,
  String surfaceKind = 'editor',
  Map<String, dynamic>? layout,
}) {
  return HtmlElementView.fromTagName(
    key: ValueKey('framecast-surface-$surfaceKind-${textureId ?? 0}'),
    tagName: 'div',
    onElementCreated: (element) {
      _attachPreview(element as JSObject, surfaceKind);
    },
  );
}
