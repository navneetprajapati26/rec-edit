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
    theme: desktopTheme(),
    home: const LibraryScreen(),
  );
}
