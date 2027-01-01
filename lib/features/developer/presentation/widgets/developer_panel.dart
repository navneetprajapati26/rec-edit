import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../controllers/developer_controller.dart';

class DeveloperPanel extends ConsumerWidget {
  const DeveloperPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final developer = ref.watch(developerProvider);
    final notifier = ref.read(developerProvider.notifier);
    final info = developer.information;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('Developer tools', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 12),
        OutlinedButton(
          onPressed: developer.busy ? null : notifier.loadInformation,
          child: const Text('Get system information'),
        ),
        if (info != null)
          SelectableText(
            'Device: ${info.deviceName}\n'
            'macOS: ${info.macOSVersion}\n'
            'Architecture: ${info.processorArchitecture}\n'
            'Displays: ${info.availableDisplayCount}\n'
            'Native app version: ${developer.nativeVersion}',
          ),
        const SizedBox(height: 20),
        Text('Timer tick · ${developer.tick}'),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          children: [
            FilledButton(
              onPressed: developer.busy || developer.running
                  ? null
                  : notifier.start,
              child: const Text('Start timer'),
            ),
            OutlinedButton(
              onPressed: developer.busy || !developer.running
                  ? null
                  : notifier.stop,
              child: const Text('Stop timer'),
            ),
          ],
        ),
        if (developer.error case final message?) SelectableText(message),
      ],
    );
  }
}
