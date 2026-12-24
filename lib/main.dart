import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'features/library/library_screen.dart';
import 'features/library/workspace.dart';

void main() => runApp(const ProviderScope(child: FrameCastApp()));

class FrameCastApp extends StatelessWidget {
  const FrameCastApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'FrameCast',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: accent,
        brightness: Brightness.dark,
      ).copyWith(primary: accent, surface: panel),
      scaffoldBackgroundColor: const Color(0xff17181c),
      visualDensity: VisualDensity.compact,
      dividerColor: line,
      dividerTheme: const DividerThemeData(color: line),
      inputDecorationTheme: InputDecorationTheme(
        isDense: true,
        filled: true,
        fillColor: const Color(0xff2a2c33),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 10,
          vertical: 12,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide.none,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(40, 40),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
      ),
    ),
    home: const LibraryScreen(),
  );
}
