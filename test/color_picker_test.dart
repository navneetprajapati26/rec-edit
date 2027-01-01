import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recedit/core/theme/desktop.dart';
import 'package:recedit/features/editor/presentation/widgets/color_picker.dart';

void main() {
  testWidgets(
    'ColorPalettePicker hides inline hex/RGB inputs and opens spectrum dialog for custom colors',
    (tester) async {
      String? picked = '0D1721';
      await tester.pumpWidget(
        MaterialApp(
          theme: desktopTheme(),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (_, setState) => ColorPalettePicker(
                label: 'Background',
                value: picked,
                presets: const [
                  ColorPreset('Midnight', '0D1721'),
                  ColorPreset('White', 'FFFFFF'),
                ],
                onChanged: (next) => setState(() => picked = next),
              ),
            ),
          ),
        ),
      );

      // No inline hex or RGB text inputs should be rendered.
      expect(find.byType(TextField), findsNothing);

      // Tap direct swatch updates immediately.
      await tester.tap(find.byTooltip('White'));
      await tester.pumpAndSettle();
      expect(picked, 'FFFFFF');

      // Tap final custom color button -> opens dialog with Hex, RGB & spectrum.
      await tester.tap(find.byKey(const ValueKey('custom-color-button')));
      await tester.pumpAndSettle();

      final hexField = find.byKey(const ValueKey('custom-color-hex-field'));
      final rField = find.byKey(const ValueKey('custom-color-r-field'));
      final gField = find.byKey(const ValueKey('custom-color-g-field'));
      final bField = find.byKey(const ValueKey('custom-color-b-field'));
      expect(hexField, findsOneWidget);
      expect(rField, findsOneWidget);
      expect(gField, findsOneWidget);
      expect(bField, findsOneWidget);

      // Typing hex syncs RGB.
      await tester.enterText(hexField, 'FF8000');
      await tester.pump();
      expect(tester.widget<TextField>(rField).controller!.text, '255');
      expect(tester.widget<TextField>(gField).controller!.text, '128');
      expect(tester.widget<TextField>(bField).controller!.text, '0');

      // Typing RGB syncs hex.
      await tester.enterText(rField, '16');
      await tester.enterText(gField, '185');
      await tester.enterText(bField, '129');
      await tester.pump();
      expect(tester.widget<TextField>(hexField).controller!.text, '10B981');

      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();
      expect(picked, '10B981');
    },
  );
}
