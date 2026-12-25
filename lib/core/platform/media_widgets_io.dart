import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

const _viewMetaChannel = MethodChannel('framecast/view_meta');

Widget platformImage(
  String path, {
  BoxFit fit = BoxFit.cover,
  int? cacheWidth,
  Widget Function(BuildContext, Object, StackTrace?)? errorBuilder,
}) => Image.file(
  File(path),
  fit: fit,
  cacheWidth: cacheWidth,
  errorBuilder: errorBuilder,
);

Future<void> evictPlatformImage(String path) => FileImage(File(path)).evict();

Widget platformPreviewSurface({
  required int? textureId,
  String surfaceKind = 'editor',
  Map<String, dynamic>? layout,
}) {
  if (textureId == null || textureId < 0) return const SizedBox.shrink();
  if (!Platform.isAndroid) {
    return Texture(textureId: textureId);
  }
  if (layout != null) {
    return _AndroidCompositedSurface(
      key: ValueKey('android-comp-$surfaceKind-$textureId'),
      fallbackTextureId: textureId,
      surfaceKind: surfaceKind,
      layout: layout,
    );
  }
  return _AndroidAspectTexture(
    key: ValueKey('android-tex-$surfaceKind-$textureId'),
    textureId: textureId,
    surfaceKind: surfaceKind,
  );
}

Color _hexColor(Object? raw, {Color fallback = const Color(0xff0d1721)}) {
  final s = (raw as String? ?? '').replaceFirst('#', '').trim();
  if (s.length != 6) return fallback;
  final parsed = int.tryParse('ff$s', radix: 16);
  return parsed == null ? fallback : Color(parsed);
}

/// GPU-composited multi-layer surface for Android Studio & Editor.
/// Places BOTH the screen recording frame and webcam frame according to the
/// shared layout JSON (supports Mobile Reels / Shorts 9:16, YouTube Tutorial,
/// Circular Webcam Overlay, live dragging/resizing, borders, padding, mirror).
class _AndroidCompositedSurface extends StatefulWidget {
  const _AndroidCompositedSurface({
    super.key,
    required this.fallbackTextureId,
    required this.surfaceKind,
    required this.layout,
  });

  final int fallbackTextureId;
  final String surfaceKind;
  final Map<String, dynamic> layout;

  @override
  State<_AndroidCompositedSurface> createState() =>
      _AndroidCompositedSurfaceState();
}

class _AndroidCompositedSurfaceState extends State<_AndroidCompositedSurface> {
  int? _screenTexId;
  int? _cameraTexId;
  double _screenW = 1280;
  double _screenH = 720;
  double _cameraW = 720;
  double _cameraH = 1280;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _loadLayers();
  }

  Future<void> _loadLayers() async {
    try {
      final result = await _viewMetaChannel.invokeMapMethod<String, dynamic>(
        'layers',
        {'kind': widget.surfaceKind},
      );
      if (!mounted || result == null) return;
      setState(() {
        _screenTexId = (result['screenTextureId'] as num?)?.toInt();
        _cameraTexId = (result['cameraTextureId'] as num?)?.toInt();
        final sw = (result['screenWidth'] as num?)?.toDouble() ?? 0;
        final sh = (result['screenHeight'] as num?)?.toDouble() ?? 0;
        final cw = (result['cameraWidth'] as num?)?.toDouble() ?? 0;
        final ch = (result['cameraHeight'] as num?)?.toDouble() ?? 0;
        if (sw > 0 && sh > 0) {
          _screenW = sw;
          _screenH = sh;
        }
        if (cw > 0 && ch > 0) {
          _cameraW = cw;
          _cameraH = ch;
        }
        _loaded = true;
      });
    } catch (_) {
      if (mounted) setState(() => _loaded = true);
    }
  }

  Widget _buildLayer({
    required String keyName,
    required Map<String, dynamic> frame,
    required double scale,
    required int? textureId,
    required double mediaW,
    required double mediaH,
    required bool isStudioScreenPlaceholder,
  }) {
    if (frame['visible'] == false) return const SizedBox.shrink();
    final x = ((frame['x'] as num?)?.toDouble() ?? 0) * scale;
    final y = ((frame['y'] as num?)?.toDouble() ?? 0) * scale;
    final w = ((frame['width'] as num?)?.toDouble() ?? 0) * scale;
    final h = ((frame['height'] as num?)?.toDouble() ?? 0) * scale;
    final pad = ((frame['padding'] as num?)?.toDouble() ?? 0) * scale;
    final borderW = ((frame['border'] as num?)?.toDouble() ?? 0) * scale;
    final shape = frame['shape'] as String? ?? 'rounded';
    final radius = shape == 'circle'
        ? 9999.0
        : shape == 'rectangle'
        ? 0.0
        : ((frame['radius'] as num?)?.toDouble() ?? 32) * scale;
    final fill = frame['fill'] == true;
    final mirror = frame['mirror'] == true;
    final opacity = ((frame['opacity'] as num?)?.toDouble() ?? 1.0).clamp(
      0.0,
      1.0,
    );

    Widget content;
    if (textureId != null && textureId >= 0) {
      Widget tex = SizedBox(
        width: mediaW,
        height: mediaH,
        child: Texture(textureId: textureId),
      );
      if (mirror) {
        tex = Transform.flip(flipX: true, child: tex);
      }
      content = FittedBox(
        fit: fill ? BoxFit.cover : BoxFit.contain,
        clipBehavior: Clip.hardEdge,
        child: tex,
      );
    } else if (isStudioScreenPlaceholder) {
      content = ColoredBox(
        color: const Color(0xff162032),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: const [
                Icon(
                  Icons.screen_share_rounded,
                  color: Color(0xff5b8cff),
                  size: 28,
                ),
                SizedBox(height: 6),
                Text(
                  'Screen capture',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Color(0xffe2e8f0),
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                SizedBox(height: 2),
                Text(
                  'Switch apps while recording',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Color(0xff8b98b1), fontSize: 10),
                ),
              ],
            ),
          ),
        ),
      );
    } else {
      return const SizedBox.shrink();
    }

    return Positioned(
      left: x,
      top: y,
      width: w,
      height: h,
      child: Opacity(
        opacity: opacity,
        child: Container(
          padding: EdgeInsets.all(pad),
          decoration: BoxDecoration(
            color: _hexColor(frame['matte']),
            borderRadius: BorderRadius.circular(radius),
            border: borderW > 0
                ? Border.all(
                    color: _hexColor(
                      frame['borderColor'],
                      fallback: Colors.white,
                    ),
                    width: borderW,
                  )
                : isStudioScreenPlaceholder
                ? Border.all(color: const Color(0xff252f45))
                : null,
          ),
          clipBehavior: Clip.antiAlias,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(
              (radius - pad).clamp(0.0, 9999.0),
            ),
            child: content,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final layout = widget.layout;
    final cw = (layout['width'] as num?)?.toDouble() ?? 1920;
    final screenFrame = Map<String, dynamic>.from(
      layout['screen'] as Map? ?? const {},
    );
    final cameraFrame = Map<String, dynamic>.from(
      layout['camera'] as Map? ?? const {},
    );

    final isStudio = widget.surfaceKind == 'studio';
    final effectiveScreenTex = isStudio ? null : _screenTexId;
    final effectiveCameraTex = isStudio
        ? (_cameraTexId ?? widget.fallbackTextureId)
        : _cameraTexId;

    return ColoredBox(
      color: _hexColor(layout['color']),
      child: LayoutBuilder(
        builder: (_, box) {
          final scale = box.maxWidth / cw;
          if (!_loaded && !isStudio) {
            return Center(
              child: FittedBox(
                fit: BoxFit.contain,
                child: SizedBox(
                  width: _screenW,
                  height: _screenH,
                  child: Texture(textureId: widget.fallbackTextureId),
                ),
              ),
            );
          }
          return Stack(
            fit: StackFit.expand,
            children: [
              _buildLayer(
                keyName: 'screen',
                frame: screenFrame,
                scale: scale,
                textureId: effectiveScreenTex,
                mediaW: _screenW,
                mediaH: _screenH,
                isStudioScreenPlaceholder: isStudio,
              ),
              _buildLayer(
                keyName: 'camera',
                frame: cameraFrame,
                scale: scale,
                textureId: effectiveCameraTex,
                mediaW: _cameraW,
                mediaH: _cameraH,
                isStudioScreenPlaceholder: false,
              ),
            ],
          );
        },
      ),
    );
  }
}

class _AndroidAspectTexture extends StatefulWidget {
  const _AndroidAspectTexture({
    super.key,
    required this.textureId,
    required this.surfaceKind,
  });

  final int textureId;
  final String surfaceKind;

  @override
  State<_AndroidAspectTexture> createState() => _AndroidAspectTextureState();
}

class _AndroidAspectTextureState extends State<_AndroidAspectTexture> {
  double _width = 16;
  double _height = 9;

  @override
  void initState() {
    super.initState();
    _loadSize();
  }

  Future<void> _loadSize() async {
    try {
      final result = await _viewMetaChannel.invokeMapMethod<String, dynamic>(
        'size',
        {'kind': widget.surfaceKind},
      );
      if (!mounted || result == null) return;
      final w = (result['width'] as num?)?.toDouble() ?? 0;
      final h = (result['height'] as num?)?.toDouble() ?? 0;
      if (w > 0 && h > 0) {
        setState(() {
          _width = w;
          _height = h;
        });
      }
    } catch (_) {
      // Keep default aspect ratio if channel unavailable (e.g., widget tests).
    }
  }

  @override
  Widget build(BuildContext context) => ClipRect(
    child: FittedBox(
      fit: BoxFit.contain,
      child: SizedBox(
        width: _width,
        height: _height,
        child: Texture(textureId: widget.textureId),
      ),
    ),
  );
}
