import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'core/platform/platform_selection.dart';
import 'core/theme/desktop.dart';
import 'core/workspace/workspace.dart';
import 'features/publish/presentation/widgets/publish_notices.dart';
import 'features/library/presentation/screens/library_screen.dart';

void main() => runApp(
  // A failure, such as a refused permission, must show at once.
  ProviderScope(retry: (_, _) => null, child: const RECeditApp()),
);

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
    builder: (_, child) => PublishNotices(child: child!),
    home: const LibraryScreen(),
  );
}
