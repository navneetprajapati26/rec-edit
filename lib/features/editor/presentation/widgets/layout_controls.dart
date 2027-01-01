import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/desktop.dart';
import '../../../../core/widgets/controls.dart';
import '../../../../core/widgets/dialogs.dart';
import '../../../../core/workspace/workspace.dart';
import '../../../library/presentation/screens/settings.dart';
import '../../domain/edit_model.dart';
import 'color_picker.dart';
import 'preset_dialog.dart';
import 'track_header.dart';

typedef ChangeLayout = void Function(void Function(Json) mutate);

void resizeLayer(
  Json frame,
  double width,
  double height,
  double limitW,
  double limitH, {
  bool vertical = false,
}) {
  final ratio = frame['shape'] == 'circle'
      ? 1.0
      : (frame['width'] / frame['height']) as double;
  if ((frame['locked'] ?? true) == true || frame['shape'] == 'circle') {
    final minimum = min(min(limitW, limitH * ratio), max(24.0, 24 * ratio));
    width = (vertical ? height * ratio : width).clamp(
      minimum,
      min(limitW, limitH * ratio),
    );
    height = width / ratio;
  } else {
    width = width.clamp(min(24.0, limitW), limitW);
    height = height.clamp(min(24.0, limitH), limitH);
  }
  frame['width'] = width;
  frame['height'] = height;
}

void moveLayer(
  Json frame,
  Json layout,
  double dx,
  double dy, {
  bool snap = false,
}) {
  for (final axis in ['x', 'y']) {
    final key = axis == 'x' ? 'width' : 'height';
    final double maxValue = max(0.0, (layout[key] - frame[key]).toDouble());
    double value = (frame[axis] + (axis == 'x' ? dx : dy)).clamp(0.0, maxValue);
    if (snap) {
      final other = identical(layout['screen'], frame)
          ? layout['camera']
          : layout['screen'];
      final double origin = other[axis] + 0.0,
          extent = other[key] + 0.0,
          span = frame[key] + 0.0;
      for (final edge in [
        0.0,
        maxValue / 2,
        maxValue,
        if (other['visible'] != false) ...[
          origin,
          origin + extent,
          origin - span,
          origin + extent - span,
        ],
      ]) {
        if (edge < 0 || edge > maxValue) continue;
        if ((value - edge).abs() < layout[key] * .006) value = edge;
      }
    }
    frame[axis] = value;
  }
}

class LayerCanvas extends StatefulWidget {
  const LayerCanvas({
    super.key,
    required this.layout,
    required this.selected,
    required this.select,
    required this.change,
    required this.begin,
    required this.end,
    required this.child,
    required this.editable,
    this.screenEditable = true,
    this.trackFrames = const [],
    this.snap = true,
    this.safe = false,
  });
  final Json layout;
  final String selected;
  final ValueChanged<String> select;
  final ChangeLayout change;
  final VoidCallback begin, end;
  final Widget child;
  final bool editable, screenEditable, snap, safe;

  /// Video tracks, back to front, whose frames are outlined as a guide.
  final List<Json> trackFrames;
  @override
  State<LayerCanvas> createState() => _LayerCanvasState();
}

class _LayerCanvasState extends State<LayerCanvas> {
  Json? origin;
  Offset delta = Offset.zero;
  @override
  Widget build(BuildContext context) {
    final layout = widget.layout;
    return AspectRatio(
      aspectRatio: layout['width'] / layout['height'],
      child: LayoutBuilder(
        builder: (_, box) {
          final double s = box.maxWidth / layout['width'];
          Widget layerView(String key) {
            final frame = layout[key] as Json;
            final active = key == widget.selected;
            void begin(DragStartDetails details) {
              origin = clone(frame);
              delta = Offset.zero;
              widget.begin();
              widget.select(key);
            }

            void end() {
              widget.end();
              setState(() => origin = null);
            }

            void drag(DragUpdateDetails details, [Alignment? corner]) {
              if (origin == null) return;
              delta += details.delta / s;
              widget.change((next) {
                final f = next[key] = clone(origin!);
                if (corner == null) {
                  moveLayer(f, next, delta.dx, delta.dy, snap: widget.snap);
                  return;
                }
                final double right = f['x'] + f['width'] + 0.0;
                final double bottom = f['y'] + f['height'] + 0.0;
                resizeLayer(
                  f,
                  f['width'] + delta.dx * corner.x,
                  f['height'] + delta.dy * corner.y,
                  corner.x < 0 ? right : next['width'] - f['x'] + 0.0,
                  corner.y < 0 ? bottom : next['height'] - f['y'] + 0.0,
                  vertical:
                      corner.x == 0 ||
                      corner.y != 0 && delta.dy.abs() > delta.dx.abs(),
                );
                if (corner.x < 0) f['x'] = right - f['width'];
                if (corner.y < 0) f['y'] = bottom - f['height'];
              });
            }

            return Positioned(
              left: frame['x'] * s,
              top: frame['y'] * s,
              width: frame['width'] * s,
              height: frame['height'] * s,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  MouseRegion(
                    cursor: SystemMouseCursors.move,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => widget.select(key),
                      onPanStart: begin,
                      onPanUpdate: drag,
                      onPanEnd: (_) => end(),
                      onPanCancel: end,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          border: active
                              ? Border.all(color: accent, width: 1.5)
                              : null,
                        ),
                      ),
                    ),
                  ),
                  if (active)
                    for (final corner in [
                      Alignment.centerLeft,
                      Alignment.centerRight,
                      Alignment.topCenter,
                      Alignment.bottomCenter,
                      Alignment.topLeft,
                      Alignment.topRight,
                      Alignment.bottomLeft,
                      Alignment.bottomRight,
                    ])
                      Align(
                        alignment: corner,
                        child: MouseRegion(
                          cursor: corner.x == 0
                              ? SystemMouseCursors.resizeUpDown
                              : corner.y == 0
                              ? SystemMouseCursors.resizeLeftRight
                              : corner.x == corner.y
                              ? SystemMouseCursors.resizeUpLeftDownRight
                              : SystemMouseCursors.resizeUpRightDownLeft,
                          child: GestureDetector(
                            onPanStart: begin,
                            onPanUpdate: (d) => drag(d, corner),
                            onPanEnd: (_) => end(),
                            onPanCancel: end,
                            child: Container(
                              width: 12,
                              height: 12,
                              decoration: BoxDecoration(
                                color: Colors.white,
                                border: Border.all(color: accent, width: 2),
                              ),
                            ),
                          ),
                        ),
                      ),
                ],
              ),
            );
          }

          return Stack(
            fit: StackFit.expand,
            children: [
              GestureDetector(
                onTap: () => widget.select('layout'),
                child: widget.child,
              ),
              if (widget.safe)
                for (final inset in [.05, .10])
                  Positioned.fill(
                    child: IgnorePointer(
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: box.maxWidth * inset,
                          vertical: box.maxHeight * inset,
                        ),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            border: Border.all(color: Colors.white54),
                          ),
                        ),
                      ),
                    ),
                  ),
              for (final track in widget.trackFrames)
                Positioned(
                  left: track['frame']['x'] * s,
                  top: track['frame']['y'] * s,
                  width: track['frame']['width'] * s,
                  height: track['frame']['height'] * s,
                  child: IgnorePointer(child: _TrackFrameGuide(track)),
                ),
              if (widget.editable)
                for (final key in ['screen', 'camera'])
                  if (layout[key]['visible'] &&
                      (key != 'screen' || widget.screenEditable))
                    layerView(key),
              if (origin != null) ...[
                Center(
                  child: IgnorePointer(
                    child: Container(
                      width: 1,
                      color: accent.withValues(alpha: .55),
                    ),
                  ),
                ),
                Center(
                  child: IgnorePointer(
                    child: Container(
                      height: 1,
                      color: accent.withValues(alpha: .55),
                    ),
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// Dashed outline with the track's name, for a track that has no clip yet.
class _TrackFrameGuide extends StatelessWidget {
  const _TrackFrameGuide(this.track);
  final Json track;

  @override
  Widget build(BuildContext context) {
    final color = Color.lerp(trackColor(context, track), Colors.white, 0.45)!;
    return CustomPaint(
      painter: _DashedFramePainter(color, track['frame']['shape'] == 'circle'),
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: Align(
          alignment: track['frame']['shape'] == 'circle'
              ? Alignment.center
              : Alignment.topLeft,
          child: Text(
            track['name'] as String,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ),
      ),
    );
  }
}

class _DashedFramePainter extends CustomPainter {
  _DashedFramePainter(this.color, this.oval);
  final Color color;
  final bool oval;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(1);
    final path = Path();
    if (oval) {
      path.addOval(rect);
    } else {
      path.addRRect(RRect.fromRectAndRadius(rect, const Radius.circular(6)));
    }
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    for (final metric in path.computeMetrics()) {
      for (var at = 0.0; at < metric.length; at += 10) {
        canvas.drawPath(metric.extractPath(at, at + 6), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DashedFramePainter old) =>
      old.color != color || old.oval != oval;
}

class Entry extends StatefulWidget {
  const Entry(this.label, this.value, this.submit, {super.key, this.history});
  final EditHistory? history;
  final String label;
  final Object value;
  final ValueChanged<String> submit;
  @override
  State<Entry> createState() => _EntryState();
}

class _EntryState extends State<Entry> {
  double drag = 0;
  final focus = FocusNode();
  String get formatted => widget.value is double
      ? (widget.value as double).toStringAsFixed(1)
      : widget.value.toString();
  late final field = TextEditingController(text: formatted);
  @override
  void initState() {
    super.initState();
    focus.addListener(commit);
  }

  void commit() {
    if (focus.hasFocus || field.text == formatted) return;
    widget.submit(field.text);
    field.text = formatted;
  }

  @override
  void didUpdateWidget(Entry oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!focus.hasFocus && field.text != formatted) field.text = formatted;
  }

  @override
  void dispose() {
    focus.dispose();
    field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: TextField(
      focusNode: focus,
      controller: field,
      decoration: InputDecoration(
        labelText: widget.label,
        suffixIconConstraints: const BoxConstraints.tightFor(
          width: 20,
          height: 24,
        ),
        suffixIcon: widget.value is! num
            ? null
            : MouseRegion(
                cursor: SystemMouseCursors.resizeLeftRight,
                child: GestureDetector(
                  onDoubleTap: () {
                    focus.requestFocus();
                    field.selection = TextSelection(
                      baseOffset: 0,
                      extentOffset: field.text.length,
                    );
                  },
                  onHorizontalDragStart: (_) {
                    widget.history?.begin();
                    drag = (widget.value as num).toDouble();
                  },
                  onHorizontalDragUpdate: (d) {
                    drag += d.delta.dx;
                    widget.submit(drag.toString());
                  },
                  onHorizontalDragEnd: (_) => widget.history?.end(),
                  onHorizontalDragCancel: () => widget.history?.end(),
                  child: const Icon(Icons.unfold_more, size: 14),
                ),
              ),
      ),
      onTapOutside: (_) => focus.unfocus(),
      onEditingComplete: focus.unfocus,
    ),
  );
}

class LayoutControls extends ConsumerWidget {
  const LayoutControls({
    super.key,
    required this.layout,
    required this.change,
    this.applyPreset,
    this.current,
    this.history,
    required this.selected,
    required this.select,
    this.screenLayerDisabled = false,
    this.screenLayerDisabledMessage =
        'No screen track yet — add visual clips to use this layer',
  });
  final EditHistory? history;
  final Json layout;
  final ChangeLayout change;

  /// Applies a chosen preset. By default it replaces the layout.
  final void Function(String name, Json preset)? applyPreset;

  /// What 'Save preset' stores, when that is more than [layout].
  final Json? current;
  final String selected;
  final ValueChanged<String> select;
  final bool screenLayerDisabled;
  final String screenLayerDisabledMessage;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ws = ref.watch(workspaceProvider);
    final api = ref.read(workspaceProvider.notifier).api;
    final key = selected;
    final frame = layout[key] as Json?;
    void set(String field, Object? value) =>
        change((next) => (frame == null ? next : next[key])[field] = value);
    void apply(Json value) => change((next) {
      next
        ..clear()
        ..addAll(presetLayout(value));
    });
    void pickPreset(String name, Json preset) =>
        applyPreset == null ? apply(preset) : applyPreset!(name, preset);
    Widget color(String name, String field) {
      final fallback = field == 'borderColor' ? 'FFFFFF' : '0D1721';
      final value = ((frame ?? layout)[field] as String?) ?? fallback;
      void submit(String? raw) {
        final hex = normalizeHexColor(raw);
        if (hex != null) {
          set(field, hex);
        } else {
          message(context, 'Enter six hexadecimal digits.');
        }
      }

      return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: ColorPalettePicker(
          label: name,
          value: value,
          fallbackHex: value,
          presets: const [
            ColorPreset('Midnight', '0D1721'),
            ColorPreset('Black', '000000'),
            ColorPreset('White', 'FFFFFF'),
            ColorPreset('Slate', '26364E'),
            ColorPreset('Plum', '524079'),
            ColorPreset('Forest', '376357'),
            ColorPreset('Peach', 'F7B381'),
            ColorPreset('Coral', 'EA6172'),
          ],
          onChanged: submit,
        ),
      );
    }

    Widget flag(String title, String field) => SwitchListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      title: Text(title),
      value:
          ((frame ?? layout)[field] as bool?) ??
          (field == 'visible' || field == 'locked'),
      onChanged: (v) => set(field, v),
    );
    Widget numeric(String field) {
      return Entry(
        field[0].toUpperCase() + field.substring(1),
        (frame ?? layout)[field] ?? (field == 'radius' ? 32.0 : 0.0),
        (text) {
          final value = double.tryParse(text);
          if (value == null || !value.isFinite) return;
          change((next) {
            if (frame == null) {
              final w = field == 'width'
                  ? value
                  : (next['width'] as num).toDouble();
              final h = field == 'height'
                  ? value
                  : (next['height'] as num).toDouble();
              if (min(w, h) < 64 ||
                  max(w, h) > 8192 ||
                  max(w, h) > min(w, h) * 3) {
                message(
                  context,
                  'Use dimensions from 64 to 8192 and a ratio up to 3:1.',
                );
                return;
              }
              resizeCanvas(next, w, h);
              return;
            }
            final f = next[key] as Json;
            if (field == 'width' || field == 'height') {
              resizeLayer(
                f,
                field == 'width' ? value : f['width'] + 0.0,
                field == 'height' ? value : f['height'] + 0.0,
                next['width'] + 0.0,
                next['height'] + 0.0,
                vertical: field == 'height',
              );
            } else {
              f[field] = value.clamp(0, 8192);
            }
            moveLayer(f, next, 0, 0);
          });
        },
        history: history,
      );
    }

    Widget pair(String a, String b) => Row(
      children: [
        Expanded(child: numeric(a)),
        const SizedBox(width: 8),
        Expanded(child: numeric(b)),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainer,
            borderRadius: radius,
            border: Border.all(
              color: Theme.of(context).colorScheme.outline,
            ),
          ),
          child: choices<String>(
            matchingPreset(current ?? layout, ws.presets),
            {for (final name in ws.presets.keys) name: name},
            (name) => pickPreset(name, ws.presets[name]!),
            hint: 'Custom layout',
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          children: [
            TextButton.icon(
              icon: const Icon(Icons.bookmark_add_outlined, size: 15),
              onPressed: () => savePreset(context, ref, current ?? layout),
              label: const Text('Save preset'),
            ),
            TextButton.icon(
              icon: const Icon(Icons.restore_rounded, size: 15),
              onPressed: () => pickPreset(tutorial, builtins()[tutorial]!),
              label: const Text('Reset'),
            ),
          ],
        ),
        const SizedBox(height: 10),
        // Modern segmented switcher: Canvas / Screen / Camera
        Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerLowest,
            borderRadius: radius,
            border: Border.all(
              color: Theme.of(context).colorScheme.outlineVariant,
            ),
          ),
          child: Row(
            children: [
              for (final k in ['layout', 'screen', 'camera'])
                Expanded(
                  child: Material(
                    color: k == key
                        ? Theme.of(context).colorScheme.surfaceBright
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(9),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(9),
                      onTap: () => select(k),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Center(
                          child: Text(
                            k == 'layout'
                                ? 'Canvas'
                                : k == 'screen'
                                ? 'Screen'
                                : 'Camera',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: k == key
                                  ? Theme.of(context).colorScheme.onSurface
                                  : Theme.of(context)
                                        .colorScheme
                                        .onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (frame != null && key == 'screen' && screenLayerDisabled) ...[
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainer,
              borderRadius: radius,
              border: Border.all(
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.info_outline_rounded,
                  size: 18,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    screenLayerDisabledMessage,
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ] else if (frame == null) ...[
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final ratio in [
                (1920, 1080, '16:9'),
                (1080, 1920, '9:16'),
                (1080, 1080, '1:1'),
              ])
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(64, 36),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                  onPressed: () => change(
                    (n) => resizeCanvas(
                      n,
                      ratio.$1.toDouble(),
                      ratio.$2.toDouble(),
                    ),
                  ),
                  child: Text(ratio.$3),
                ),
            ],
          ),
          const SizedBox(height: 8),
          pair('width', 'height'),
          OutlinedButton.icon(
            icon: const Icon(Icons.image_outlined),
            label: Text(
              layout['imageID'] == null
                  ? 'Choose background image'
                  : 'Replace background image',
            ),
            onPressed: () async {
              try {
                final id = await api.chooseBackground();
                if (id != null && context.mounted) set('imageID', id);
              } catch (error) {
                if (context.mounted) message(context, error);
              }
            },
          ),
          if (layout['imageID'] != null)
            TextButton(
              onPressed: () => set('imageID', null),
              child: const Text('Remove image'),
            ),
          color('Background', 'color'),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Linear gradient'),
            value: layout['gradient'] != null,
            onChanged: (v) => set('gradient', v ? '524079' : null),
          ),
          if (layout['gradient'] != null) color('End color', 'gradient'),
        ] else ...[
          const PanelBar('Transform'),
          flag('Visible', 'visible'),
          pair('x', 'y'),
          pair('width', 'height'),
          flag('Lock aspect ratio', 'locked'),
          choices<String>(frame['fill'] == true ? 'fill' : 'fit', {
            'fit': 'Aspect fit',
            'fill': 'Aspect fill',
          }, (v) => set('fill', v == 'fill')),
          const SizedBox(height: 12),
          choices<String>(
            (frame['shape'] as String?) ?? 'rounded',
            {
              'rectangle': 'Rectangle',
              'rounded': 'Rounded rectangle',
              if (key == 'camera') 'circle': 'Circle',
            },
            (v) => change((n) {
              final f = n[key];
              f['shape'] = v;
              if (v == 'circle') {
                f['width'] = f['height'] = min(
                  f['width'] as num,
                  f['height'] as num,
                );
              }
            }),
          ),
          if (key == 'camera') flag('Mirror horizontally', 'mirror'),
          if (frame['shape'] == 'rounded') numeric('radius'),
          ExpansionTile(
            title: const Text('Appearance & crop'),
            children: [
              Row(
                children: [
                  const Text('Opacity'),
                  Expanded(
                    child: Slider(
                      value: (frame['opacity'] ?? 1) + 0.0,
                      onChangeStart: (_) => history?.begin(),
                      onChangeEnd: (_) => history?.end(),
                      onChanged: (v) => set('opacity', v),
                    ),
                  ),
                ],
              ),
              for (final (i, title) in [
                'Left',
                'Top',
                'Right',
                'Bottom',
              ].indexed)
                Row(
                  children: [
                    Text(title),
                    Expanded(
                      child: Slider(
                        max: .49,
                        value: ((frame['crop']?[i] ?? 0) as num)
                            .toDouble()
                            .clamp(0, .49),
                        onChangeStart: (_) => history?.begin(),
                        onChangeEnd: (_) => history?.end(),
                        onChanged: (v) {
                          final crop = List<dynamic>.from(
                            frame['crop'] ?? [0, 0, 0, 0],
                          );
                          crop[i] = min(v, .999 - (crop[(i + 2) % 4] as num));
                          set('crop', crop);
                        },
                      ),
                    ),
                  ],
                ),
              TextButton(
                onPressed: () => change((n) {
                  n[key].remove('crop');
                  n[key].remove('opacity');
                }),
                child: const Text('Reset crop & opacity'),
              ),
            ],
          ),
          pair('border', 'padding'),
          color('Border', 'borderColor'),
          color('Frame matte', 'matte'),
          TextButton(
            onPressed: () => change((n) {
              final reset = builtins()[tutorial]!;
              resizeCanvas(reset, n['width'] + 0.0, n['height'] + 0.0);
              n[key] = reset[key];
            }),
            child: Text('Reset $key'),
          ),
        ],
      ],
    );
  }
}

class VisualClipInspector extends StatelessWidget {
  const VisualClipInspector({
    super.key,
    required this.clip,
    required this.timeline,
    required this.onUpdate,
    required this.onRemove,
    this.onBack,
    this.history,
  });

  final Json clip;
  final Timeline timeline;
  final void Function(void Function(Json clip) mutate) onUpdate;
  final VoidCallback onRemove;
  final VoidCallback? onBack;
  final EditHistory? history;

  @override
  Widget build(BuildContext context) {
    final label = (clip['label'] as String?) ?? 'Visual clip';
    final isAi = clip['origin'] == 'ai_generated';
    final fitMode = (clip['fitMode'] as String?) ?? 'fit';
    final isMuted = clip['muted'] == true;
    final volume = ((clip['volume'] as num?)?.toDouble() ?? 1.0).clamp(
      0.0,
      1.0,
    );
    final timelineStart = clip['timelineStartMs'] as int;
    final timelineEnd = clip['timelineEndMs'] as int;
    final sourceStart = clip['sourceStartMs'] as int;
    final sourceEnd = clip['sourceEndMs'] as int;
    final prompt = clip['prompt'] as String?;
    final transcriptRef = clip['transcriptRef'] as String?;
    final editedSlices = visualClipsOverlappingEditedRange([clip], timeline);
    final editedText = editedSlices.isEmpty
        ? 'Cut from edited timeline'
        : editedSlices.length == 1
        ? '${timestamp(editedSlices.first['editedStartMs'] as int, precise: true)} – ${timestamp(editedSlices.first['editedEndMs'] as int, precise: true)}'
        : '${timestamp(editedSlices.first['editedStartMs'] as int, precise: true)} – ${timestamp(editedSlices.last['editedEndMs'] as int, precise: true)} (${editedSlices.length} parts)';

    final badgeColor = isAi ? const Color(0xff3b82f6) : const Color(0xff14b8a6);

    return Container(
      margin: const EdgeInsets.only(top: 6),
      child: Material(
        color: Theme.of(context).colorScheme.surfaceContainer,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: badgeColor.withValues(alpha: 0.45)),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    isAi ? Icons.auto_awesome_rounded : Icons.movie_outlined,
                    size: 16,
                    color: Theme.of(context).colorScheme.legible(badgeColor),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: Theme.of(context).colorScheme.onSurface,
                      ),
                    ),
                  ),
                  if (onBack != null)
                    IconButton(
                      tooltip: 'Back to layout',
                      iconSize: 16,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints.tightFor(
                        width: 24,
                        height: 24,
                      ),
                      onPressed: onBack,
                      icon: Icon(
                        Icons.close_rounded,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: badgeColor.withValues(alpha: 0.16),
                    borderRadius: pillRadius,
                    border: Border.all(
                      color: badgeColor.withValues(alpha: 0.55),
                    ),
                  ),
                  child: Text(
                    isAi ? 'AI generated' : 'Imported',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: Theme.of(context).colorScheme.legible(badgeColor),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerLowest,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: Theme.of(context).colorScheme.outlineVariant,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _timingRow(
                      context,
                      'Timeline',
                      '${timestamp(timelineStart, precise: true)} – ${timestamp(timelineEnd, precise: true)}',
                    ),
                    const SizedBox(height: 4),
                    _timingRow(
                      context,
                      'Source',
                      '${timestamp(sourceStart, precise: true)} – ${timestamp(sourceEnd, precise: true)}',
                    ),
                    const SizedBox(height: 4),
                    _timingRow(context, 'Edited', editedText),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'Scaling',
                style: TextStyle(
                  fontSize: 11,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerLowest,
                  borderRadius: radius,
                  border: Border.all(
                    color: Theme.of(context).colorScheme.outlineVariant,
                  ),
                ),
                child: Row(
                  children: [
                    for (final mode in ['fit', 'fill'])
                      Expanded(
                        child: Material(
                          color: fitMode == mode
                              ? Theme.of(context)
                                    .colorScheme
                                    .surfaceBright
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(8),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(8),
                            onTap: () => onUpdate((c) => c['fitMode'] = mode),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 7),
                              child: Center(
                                child: Text(
                                  mode == 'fit' ? 'Fit' : 'Fill',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: fitMode == mode
                                        ? Theme.of(context)
                                              .colorScheme
                                              .onSurface
                                        : Theme.of(context)
                                              .colorScheme
                                              .onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: const Text('Muted'),
                value: isMuted,
                onChanged: (value) => onUpdate((c) => c['muted'] = value),
              ),
              Row(
                children: [
                  const Text('Volume', style: TextStyle(fontSize: 12)),
                  const Spacer(),
                  Text(
                    '${(volume * 100).round()}%',
                    style: TextStyle(
                      fontSize: 11,
                      color: isMuted
                          ? Theme.of(context).colorScheme.onSurfaceVariant
                          : Theme.of(context).colorScheme.onSurface,
                    ),
                  ),
                ],
              ),
              Slider(
                value: volume,
                onChangeStart: isMuted ? null : (_) => history?.begin(),
                onChangeEnd: isMuted ? null : (_) => history?.end(),
                onChanged: isMuted
                    ? null
                    : (value) => onUpdate((c) => c['volume'] = value),
              ),
              if (prompt != null && prompt.trim().isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  'Prompt',
                  style: TextStyle(
                    fontSize: 11,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 4),
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainerLowest,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: Theme.of(context).colorScheme.outlineVariant,
                    ),
                  ),
                  child: Text(
                    prompt,
                    style: const TextStyle(fontSize: 11, height: 1.4),
                  ),
                ),
              ],
              if (transcriptRef != null && transcriptRef.trim().isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  'Transcript reference',
                  style: TextStyle(
                    fontSize: 11,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  transcriptRef,
                  style: TextStyle(
                    fontSize: 11,
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                ),
              ],
              const SizedBox(height: 12),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: recordRed,
                  side: BorderSide(color: recordRed.withValues(alpha: 0.6)),
                ),
                onPressed: onRemove,
                icon: const Icon(Icons.delete_outline_rounded, size: 16),
                label: const Text('Remove Clip'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _timingRow(BuildContext context, String label, String value) => Row(
    children: [
      SizedBox(
        width: 58,
        child: Text(
          label,
          style: TextStyle(
            fontSize: 10,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ),
      Expanded(
        child: Text(
          value,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 10,
            color: Theme.of(context).colorScheme.onSurface,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
      ),
    ],
  );
}
