import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'core/platform/platform_selection.dart';
import 'features/library/library_screen.dart';
import 'features/library/workspace.dart';

void main() => runApp(const ProviderScope(child: FrameCastApp()));

class FrameCastApp extends ConsumerStatefulWidget {
  const FrameCastApp({super.key});

  @override
  ConsumerState<FrameCastApp> createState() => _FrameCastAppState();
}

class _FrameCastAppState extends ConsumerState<FrameCastApp> {
  @override
  void initState() {
    super.initState();
    // Kick off runtime capability detection (async on Web for WebCodecs/OPFS).
    ref.read(platformCapabilitiesProvider);
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'FrameCast',
    debugShowCheckedModeBanner: false,
    theme: desktopTheme(),
    home: const LibraryScreen(),
  );
}
