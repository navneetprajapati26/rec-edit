import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'core/platform/platform_selection.dart';
import 'features/library/library_screen.dart';
import 'features/library/workspace.dart';

void main() => runApp(const ProviderScope(child: RECeditApp()));

class RECeditApp extends ConsumerStatefulWidget {
  const RECeditApp({super.key});

  @override
  ConsumerState<RECeditApp> createState() => _RECeditAppState();
}

class _RECeditAppState extends ConsumerState<RECeditApp> {
  @override
  void initState() {
    super.initState();
    // Kick off runtime capability detection (async on Web for WebCodecs/OPFS).
    ref.read(platformCapabilitiesProvider);
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'RECedit',
    debugShowCheckedModeBanner: false,
    theme: desktopTheme(Brightness.light),
    darkTheme: desktopTheme(),
    themeMode: switch (ref.watch(
      workspaceProvider.select((w) => w.prefs['appearance']),
    )) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    },
    home: const LibraryScreen(),
  );
}
