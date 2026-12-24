import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'features/studio/studio_screen.dart';

void main() => runApp(const ProviderScope(child: FrameCastApp()));

class FrameCastApp extends StatelessWidget {
  const FrameCastApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'FrameCast',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF101825),
      ),
      home: const StudioScreen(),
    );
  }
}
