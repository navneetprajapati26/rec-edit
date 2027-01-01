import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/desktop.dart';

/// A single direct-pick preset swatch for [ColorPalettePicker].
class ColorPreset {
  const ColorPreset(this.label, this.hex);

  final String label;

  /// Six uppercase hex digits without `#` (e.g. `'0D1721'`), or `null` for default/none.
  final String? hex;
}

/// Normalizes a hex string (with or without leading `#`) into uppercase 6-digit `RRGGBB`.
String? normalizeHexColor(String? raw) {
  if (raw == null) return null;
  final clean = raw.trim().replaceFirst('#', '').toUpperCase();
  if (RegExp(r'^[0-9A-F]{6}$').hasMatch(clean)) return clean;
  if (RegExp(r'^[0-9A-F]{8}$').hasMatch(clean)) return clean.substring(2);
  return null;
}

Color? parseHexColor(String? raw) {
  final clean = normalizeHexColor(raw);
  if (clean == null) return null;
  final parsed = int.tryParse('FF$clean', radix: 16);
  return parsed == null ? null : Color(parsed);
}

String colorToHex(Color color) {
  final r = (color.r * 255).round().clamp(0, 255);
  final g = (color.g * 255).round().clamp(0, 255);
  final b = (color.b * 255).round().clamp(0, 255);
  return [
    r,
    g,
    b,
  ].map((v) => v.toRadixString(16).padLeft(2, '0')).join().toUpperCase();
}

/// Reusable swatch picker showing direct preset colors plus a final custom-color button
/// that opens a dialog with Hex, RGB, and a 2D HSV color spectrum.
class ColorPalettePicker extends StatelessWidget {
  const ColorPalettePicker({
    super.key,
    required this.value,
    required this.presets,
    required this.onChanged,
    this.label,
    this.swatchSize = 22,
    this.fallbackHex = '3B82F6',
  });

  final String? label;
  final String? value;
  final List<ColorPreset> presets;
  final ValueChanged<String?> onChanged;
  final double swatchSize;
  final String fallbackHex;

  @override
  Widget build(BuildContext context) {
    final normalizedValue = normalizeHexColor(value);
    final matchesPreset = presets.any(
      (p) => normalizeHexColor(p.hex) == normalizedValue,
    );
    final isCustomSelected = normalizedValue != null && !matchesPreset;
    final customColor =
        parseHexColor(normalizedValue) ??
        Theme.of(context).colorScheme.surfaceContainerHigh;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (label != null && label!.isNotEmpty) ...[
          Row(
            children: [
              Text(
                label!,
                style: TextStyle(
                  fontSize: 11,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              const Spacer(),
              Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  color:
                      parseHexColor(normalizedValue) ??
                      Theme.of(context).colorScheme.surfaceContainerHigh,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: Theme.of(context).colorScheme.outlineVariant,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
        ],
        Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final preset in presets)
              _PresetSwatch(
                label: preset.label,
                color:
                    parseHexColor(preset.hex) ??
                    Theme.of(context).colorScheme.surfaceContainerHigh,
                selected: normalizeHexColor(preset.hex) == normalizedValue,
                size: swatchSize,
                isDefault: preset.hex == null,
                onTap: () => onChanged(normalizeHexColor(preset.hex)),
              ),
            Tooltip(
              message: 'Select custom color',
              child: InkWell(
                key: const ValueKey('custom-color-button'),
                borderRadius: pillRadius,
                onTap: () async {
                  final picked = await showCustomColorDialog(
                    context,
                    initialHex: normalizedValue ?? fallbackHex,
                    title: label != null ? 'Custom $label' : 'Custom color',
                  );
                  if (picked != null) onChanged(picked);
                },
                child: Container(
                  width: swatchSize,
                  height: swatchSize,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: isCustomSelected
                        ? null
                        : const SweepGradient(
                            colors: [
                              Color(0xFFFF3B30),
                              Color(0xFFFFCC00),
                              Color(0xFF34C759),
                              Color(0xFF00C7BE),
                              Color(0xFF007AFF),
                              Color(0xFFAF52DE),
                              Color(0xFFFF2D55),
                              Color(0xFFFF3B30),
                            ],
                          ),
                    color: isCustomSelected ? customColor : null,
                    border: Border.all(
                      color: isCustomSelected
                          ? Colors.white
                          : Theme.of(context).colorScheme.outlineVariant,
                      width: isCustomSelected ? 2 : 1,
                    ),
                  ),
                  child: Icon(
                    Icons.colorize_rounded,
                    size: swatchSize * 0.56,
                    color: Colors.white,
                    shadows: const [
                      Shadow(color: Colors.black87, blurRadius: 3),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _PresetSwatch extends StatelessWidget {
  const _PresetSwatch({
    required this.label,
    required this.color,
    required this.selected,
    required this.size,
    required this.isDefault,
    required this.onTap,
  });

  final String label;
  final Color color;
  final bool selected;
  final double size;
  final bool isDefault;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final luminance = color.computeLuminance();
    final checkColor = luminance > 0.55 ? Colors.black : Colors.white;
    return Tooltip(
      message: label,
      child: InkWell(
        borderRadius: pillRadius,
        onTap: onTap,
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: Border.all(
              color: selected
                  ? Colors.white
                  : Theme.of(context).colorScheme.outlineVariant,
              width: selected ? 2 : 1,
            ),
          ),
          child: selected
              ? Icon(Icons.check_rounded, size: size * 0.58, color: checkColor)
              : isDefault
              ? Icon(
                  Icons.block_rounded,
                  size: size * 0.5,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                )
              : null,
        ),
      ),
    );
  }
}

/// Opens a reusable custom color picker dialog with 2D HSV spectrum, hue slider,
/// Hex input, and RGB inputs. Returns an uppercase 6-digit hex string or `null`.
Future<String?> showCustomColorDialog(
  BuildContext context, {
  String initialHex = '3B82F6',
  String title = 'Custom color',
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _CustomColorDialog(
      initialHex: normalizeHexColor(initialHex) ?? '3B82F6',
      title: title,
    ),
  );
}

class _CustomColorDialog extends StatefulWidget {
  const _CustomColorDialog({required this.initialHex, required this.title});

  final String initialHex;
  final String title;

  @override
  State<_CustomColorDialog> createState() => _CustomColorDialogState();
}

class _CustomColorDialogState extends State<_CustomColorDialog> {
  late HSVColor _hsv;
  late final TextEditingController _hexCtrl;
  late final TextEditingController _rCtrl;
  late final TextEditingController _gCtrl;
  late final TextEditingController _bCtrl;
  String? _error;

  @override
  void initState() {
    super.initState();
    final initial = parseHexColor(widget.initialHex) ?? const Color(0xFF3B82F6);
    _hsv = HSVColor.fromColor(initial);
    _hexCtrl = TextEditingController();
    _rCtrl = TextEditingController();
    _gCtrl = TextEditingController();
    _bCtrl = TextEditingController();
    _syncFieldsFromHsv(force: true);
  }

  @override
  void dispose() {
    _hexCtrl.dispose();
    _rCtrl.dispose();
    _gCtrl.dispose();
    _bCtrl.dispose();
    super.dispose();
  }

  Color get _currentColor => _hsv.toColor();

  void _syncFieldsFromHsv({bool force = false}) {
    final c = _currentColor;
    final hex = colorToHex(c);
    final r = (c.r * 255).round().clamp(0, 255).toString();
    final g = (c.g * 255).round().clamp(0, 255).toString();
    final b = (c.b * 255).round().clamp(0, 255).toString();
    if (force || _hexCtrl.text != hex) _hexCtrl.text = hex;
    if (force || _rCtrl.text != r) _rCtrl.text = r;
    if (force || _gCtrl.text != g) _gCtrl.text = g;
    if (force || _bCtrl.text != b) _bCtrl.text = b;
  }

  void _onHexChanged(String raw) {
    final normalized = normalizeHexColor(raw);
    if (normalized == null) {
      setState(() => _error = 'Enter 6 hex digits (e.g. 3B82F6).');
      return;
    }
    final c = parseHexColor(normalized)!;
    setState(() {
      _error = null;
      _hsv = HSVColor.fromColor(c);
      _rCtrl.text = (c.r * 255).round().clamp(0, 255).toString();
      _gCtrl.text = (c.g * 255).round().clamp(0, 255).toString();
      _bCtrl.text = (c.b * 255).round().clamp(0, 255).toString();
    });
  }

  void _onRgbChanged(String _) {
    final r = int.tryParse(_rCtrl.text.trim());
    final g = int.tryParse(_gCtrl.text.trim());
    final b = int.tryParse(_bCtrl.text.trim());
    if (r == null ||
        g == null ||
        b == null ||
        r < 0 ||
        r > 255 ||
        g < 0 ||
        g > 255 ||
        b < 0 ||
        b > 255) {
      setState(() => _error = 'RGB values must be integers from 0 to 255.');
      return;
    }
    final c = Color.fromARGB(255, r, g, b);
    setState(() {
      _error = null;
      _hsv = HSVColor.fromColor(c);
      _hexCtrl.text = colorToHex(c);
    });
  }

  void _updateSv(Offset localPosition, Size size) {
    final s = (localPosition.dx / size.width).clamp(0.0, 1.0);
    final v = (1.0 - localPosition.dy / size.height).clamp(0.0, 1.0);
    setState(() {
      _error = null;
      _hsv = _hsv.withSaturation(s).withValue(v);
      _syncFieldsFromHsv();
    });
  }

  @override
  Widget build(BuildContext context) {
    final currentHex = colorToHex(_currentColor);
    return AlertDialog(
      backgroundColor: Theme.of(context).colorScheme.surface,
      title: Row(
        children: [
          Container(
            width: 18,
            height: 18,
            decoration: BoxDecoration(
              color: _currentColor,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white54),
            ),
          ),
          const SizedBox(width: 8),
          Text(widget.title, style: const TextStyle(fontSize: 16)),
        ],
      ),
      content: SizedBox(
        width: 320,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 2D Saturation / Value spectrum
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                  height: 160,
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final boxSize = Size(
                        constraints.maxWidth,
                        constraints.maxHeight,
                      );
                      return GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTapDown: (d) => _updateSv(d.localPosition, boxSize),
                        onPanStart: (d) => _updateSv(d.localPosition, boxSize),
                        onPanUpdate: (d) => _updateSv(d.localPosition, boxSize),
                        child: CustomPaint(
                          size: boxSize,
                          painter: _SpectrumPainter(hsv: _hsv),
                        ),
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(height: 12),
              // Hue rainbow slider
              ClipRRect(
                borderRadius: pillRadius,
                child: SizedBox(
                  height: 22,
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final w = constraints.maxWidth;
                      void pickHue(double dx) {
                        final h = (dx / w).clamp(0.0, 1.0) * 360.0;
                        setState(() {
                          _error = null;
                          _hsv = _hsv.withHue(h);
                          _syncFieldsFromHsv();
                        });
                      }

                      return GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTapDown: (d) => pickHue(d.localPosition.dx),
                        onHorizontalDragStart: (d) =>
                            pickHue(d.localPosition.dx),
                        onHorizontalDragUpdate: (d) =>
                            pickHue(d.localPosition.dx),
                        child: CustomPaint(
                          size: Size(w, 22),
                          painter: _HueBarPainter(hue: _hsv.hue),
                        ),
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(height: 14),
              // Preview + Hex input
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 40,
                    decoration: BoxDecoration(
                      color: _currentColor,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: Theme.of(context).colorScheme.outlineVariant,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      key: const ValueKey('custom-color-hex-field'),
                      controller: _hexCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Hex',
                        prefixText: '#',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                      onChanged: _onHexChanged,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              // RGB inputs
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const ValueKey('custom-color-r-field'),
                      controller: _rCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'R',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                      onChanged: _onRgbChanged,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      key: const ValueKey('custom-color-g-field'),
                      controller: _gCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'G',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                      onChanged: _onRgbChanged,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      key: const ValueKey('custom-color-b-field'),
                      controller: _bCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'B',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                      onChanged: _onRgbChanged,
                    ),
                  ),
                ],
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  style: TextStyle(
                    fontSize: 11,
                    color: Theme.of(context).colorScheme.legible(warn),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _error == null
              ? () => Navigator.of(context).pop(currentHex)
              : null,
          child: const Text('Apply'),
        ),
      ],
    );
  }
}

class _SpectrumPainter extends CustomPainter {
  const _SpectrumPainter({required this.hsv});

  final HSVColor hsv;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final hueColor = HSVColor.fromAHSV(1, hsv.hue, 1, 1).toColor();
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(colors: [Colors.white, hueColor])
            .createShader(rect),
    );
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.transparent, Colors.black],
        ).createShader(rect),
    );
    final px = hsv.saturation * size.width;
    final py = (1 - hsv.value) * size.height;
    final center = Offset(px, py);
    canvas.drawCircle(
      center,
      8,
      Paint()
        ..color = Colors.black54
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );
    canvas.drawCircle(
      center,
      7,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_SpectrumPainter old) => old.hsv != hsv;
}

class _HueBarPainter extends CustomPainter {
  const _HueBarPainter({required this.hue});

  final double hue;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          colors: [
            Color(0xFFFF0000),
            Color(0xFFFFFF00),
            Color(0xFF00FF00),
            Color(0xFF00FFFF),
            Color(0xFF0000FF),
            Color(0xFFFF00FF),
            Color(0xFFFF0000),
          ],
        ).createShader(rect),
    );
    final x = (hue / 360.0).clamp(0.0, 1.0) * size.width;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(x.clamp(5, size.width - 5), size.height / 2),
          width: 8,
          height: size.height - 2,
        ),
        const Radius.circular(4),
      ),
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5,
    );
  }

  @override
  bool shouldRepaint(_HueBarPainter old) => old.hue != hue;
}
