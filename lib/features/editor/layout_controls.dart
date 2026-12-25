import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../library/settings.dart';
import '../library/workspace.dart';
import 'edit_model.dart';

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
  if (frame['locked'] || frame['shape'] == 'circle') {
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
        if (other['visible']) ...[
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
    this.snap = true,
    this.safe = false,
  });
  final Json layout;
  final String selected;
  final ValueChanged<String> select;
  final ChangeLayout change;
  final VoidCallback begin, end;
  final Widget child;
  final bool editable, snap, safe;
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
              if (widget.editable)
                for (final key in ['screen', 'camera'])
                  if (layout[key]['visible']) layerView(key),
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
    this.history,
    required this.selected,
    required this.select,
  });
  final EditHistory? history;
  final Json layout;
  final ChangeLayout change;
  final String selected;
  final ValueChanged<String> select;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ws = ref.watch(workspaceProvider);
    final key = selected;
    final frame = layout[key] as Json?;
    void set(String field, Object? value) =>
        change((next) => (frame == null ? next : next[key])[field] = value);
    void apply(Json value) => change((next) {
      next
        ..clear()
        ..addAll(clone(value));
    });
    Widget color(String name, String field) {
      final value = (frame ?? layout)[field] as String;
      void submit(String raw) {
        final hex = raw.replaceFirst('#', '').toUpperCase();
        if (RegExp(r'^[0-9A-F]{6}$').hasMatch(hex)) {
          set(field, hex);
        } else {
          message(context, 'Enter six hexadecimal digits.');
        }
      }

      return Column(
        children: [
          Entry('$name · hex', value, submit),
          Entry(
            'RGB',
            [
              for (int i = 0; i < 6; i += 2)
                int.parse(value.substring(i, i + 2), radix: 16),
            ].join(', '),
            (raw) {
              final rgb = raw
                  .split(',')
                  .map((s) => int.tryParse(s.trim()))
                  .toList();
              if (rgb.length == 3 &&
                  rgb.every((n) => n != null && n >= 0 && n <= 255)) {
                submit(
                  rgb.map((n) => n!.toRadixString(16).padLeft(2, '0')).join(),
                );
              }
            },
          ),
          Wrap(
            spacing: 6,
            children: [
              for (final hex in [
                '0D1721',
                '000000',
                'FFFFFF',
                '26364E',
                '524079',
                '376357',
                'F7B381',
                'EA6172',
              ])
                InkWell(
                  onTap: () => submit(hex),
                  child: Container(
                    height: 19,
                    width: 19,
                    decoration: BoxDecoration(
                      border: Border.all(color: line),
                      color: Color(int.parse('FF$hex', radix: 16)),
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
        ],
      );
    }

    Widget flag(String title, String field) => SwitchListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      title: Text(title),
      value: (frame ?? layout)[field],
      onChanged: (v) => set(field, v),
    );
    Widget numeric(String field) {
      return Entry(
        field[0].toUpperCase() + field.substring(1),
        (frame ?? layout)[field],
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
        const SizedBox(height: 10),
        choices<String>(
          null,
          {for (final name in ws.presets.keys) name: name},
          (name) => apply(ws.presets[name]!),
          hint: 'Apply layout preset',
        ),
        Wrap(
          children: [
            TextButton(
              onPressed: () => savePreset(context, ws, layout),
              child: const Text('Save preset'),
            ),
            TextButton(
              onPressed: () => apply(builtins()[tutorial]!),
              child: const Text('Reset layout'),
            ),
          ],
        ),
        const Divider(),
        Wrap(
          children: [
            for (final k in ['layout', 'screen', 'camera'])
              TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: k == key ? accent : muted,
                ),
                onPressed: () => select(k),
                child: Text(
                  k == 'layout'
                      ? 'Canvas'
                      : k == 'screen'
                      ? 'Screen'
                      : 'Camera',
                ),
              ),
          ],
        ),
        if (frame == null) ...[
          Wrap(
            children: [
              for (final ratio in [
                (1920, 1080, '16:9'),
                (1080, 1920, '9:16'),
                (1080, 1080, '1:1'),
              ])
                OutlinedButton(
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
                final id = await ws.api.chooseBackground();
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
          choices<String>(frame['fill'] ? 'fill' : 'fit', {
            'fit': 'Aspect fit',
            'fill': 'Aspect fill',
          }, (v) => set('fill', v == 'fill')),
          const SizedBox(height: 12),
          choices<String>(
            frame['shape'],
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
