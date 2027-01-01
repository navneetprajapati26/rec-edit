import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../controllers/developer_controller.dart';

class DeveloperPanel extends ConsumerWidget {
  const DeveloperPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.watch(developerControllerProvider);
    final info = controller.information;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('Developer tools', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 12),
        OutlinedButton(
          onPressed: controller.busy ? null : controller.loadInformation,
          child: const Text('Get system information'),
        ),
        if (info != null)
          SelectableText(
            'Device: ${info.deviceName}\n'
            'macOS: ${info.macOSVersion}\n'
            'Architecture: ${info.processorArchitecture}\n'
            'Displays: ${info.availableDisplayCount}\n'
            'Native app version: ${controller.nativeVersion}',
          ),
        const SizedBox(height: 20),
        Text('Timer tick · ${controller.tick}'),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          children: [
            FilledButton(
              onPressed: controller.busy || controller.running
                  ? null
                  : controller.start,
              child: const Text('Start timer'),
            ),
            OutlinedButton(
              onPressed: controller.busy || !controller.running
                  ? null
                  : controller.stop,
              child: const Text('Stop timer'),
            ),
          ],
        ),
        if (controller.error case final message?) SelectableText(message),
      ],
    );
  }
}
