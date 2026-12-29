import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recedit/features/library/desktop.dart';

/// WCAG contrast ratio, from 1 (same) to 21 (black on white).
double contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return (max(x, y) + 0.05) / (min(x, y) + 0.05);
}

void main() {
  final theme = desktopTheme(Brightness.light);
  final c = theme.colorScheme;
  final page = theme.scaffoldBackgroundColor;
  final surfaces = {
    'page': page,
    'panel': c.surface,
    'card': theme.cardTheme.color!,
    'tint': c.surfaceContainerHigh,
  };

  test('light surfaces step up from page to panel to card', () {
    final card = surfaces['card']!;
    expect(contrast(c.surface, page), greaterThan(1.12));
    expect(contrast(card, page), greaterThan(1.2));
    expect(contrast(card, c.surface), greaterThan(1.06));
    expect(contrast(c.surfaceContainerHigh, card), greaterThan(1.2));
    expect(contrast(c.surfaceContainerHigh, c.surface), greaterThan(1.12));
    // A selected segment sits in a well the color of the page.
    expect(contrast(c.surfaceBright, page), greaterThan(1.2));
    expect(contrast(c.secondaryContainer, page), greaterThan(1.12));
    // Cards and fields inside a dialog.
    expect(
      contrast(card, theme.dialogTheme.backgroundColor!),
      greaterThan(1.06),
    );
    for (final s in [page, c.surface, card]) {
      expect(contrast(c.outlineVariant, s), greaterThan(1.4));
    }
  });

  test('light text meets WCAG AA and control borders reach 3:1', () {
    surfaces.forEach((name, s) {
      for (final text in [
        c.onSurface,
        c.onSurfaceVariant,
        c.primary,
        c.error,
      ]) {
        expect(contrast(text, s), greaterThanOrEqualTo(4.5), reason: name);
      }
      expect(contrast(c.outline, s), greaterThanOrEqualTo(3), reason: name);
    });
    for (final text in [c.onSurface, c.onSurfaceVariant]) {
      expect(contrast(text, c.secondaryContainer), greaterThanOrEqualTo(4.5));
    }
    // Blue is for icons on the selected color, not for text.
    expect(contrast(c.primary, c.secondaryContainer), greaterThanOrEqualTo(3));
    final field =
        theme.inputDecorationTheme.enabledBorder! as OutlineInputBorder;
    expect(field.borderSide.color, c.outline);
  });

  test('status colors are readable in light and untouched in dark', () {
    final behind = [...surfaces.values, c.surfaceBright];
    for (final raw in [success, warn, recordRed]) {
      final text = c.legible(raw);
      for (final s in behind) {
        expect(contrast(text, s), greaterThanOrEqualTo(4.5));
      }
      // On its own tint, as in StatusPill.
      final pill = Color.alphaBlend(
        raw.withValues(alpha: 0.14),
        c.surfaceBright,
      );
      expect(contrast(text, pill), greaterThanOrEqualTo(4.5));
      expect(desktopTheme().colorScheme.legible(raw), raw);
    }
    expect(c.legible(accent), accent, reason: 'the brand blue already passes');
  });

  test('dark keeps its surfaces and single border color', () {
    final dark = desktopTheme();
    final d = dark.colorScheme;
    expect(dark.scaffoldBackgroundColor, appBackground);
    expect(d.surface, panel);
    expect(d.surfaceContainer, secondary);
    expect(d.surfaceContainerHigh, elevated);
    expect(d.surfaceBright, elevated);
    expect(d.mediaBadge, appBackground);
    expect(dark.dialogTheme.backgroundColor, secondary);
    expect([d.outline, d.outlineVariant], [line, line]);
  });
}
