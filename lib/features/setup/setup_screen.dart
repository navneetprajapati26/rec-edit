import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../generated/recorder.g.dart';
import 'setup_controller.dart';

class SetupScreen extends ConsumerStatefulWidget {
  const SetupScreen({super.key});
  @override
  ConsumerState<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends ConsumerState<SetupScreen> {
  late final AppLifecycleListener lifecycle;

  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(
      onResume: () => ref.read(setupProvider).refresh(),
    );
  }

  @override
  void dispose() {
    lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final setup = ref.watch(setupProvider);
    final p = setup.permissions;
    final devices = setup.inventory;
    Widget permission(
      String label,
      PermissionKind kind,
      PermissionStatus? status,
    ) {
      final text = switch (status) {
        PermissionStatus.granted => 'Granted',
        PermissionStatus.denied => 'Denied · change in System Settings',
        PermissionStatus.restricted => 'Restricted by system policy',
        PermissionStatus.notDetermined => 'Not requested',
        PermissionStatus.notGranted => 'Access not available',
        null => 'Unknown',
      };
      return ListTile(
        title: Text(label),
        subtitle: Text(text),
        trailing: TextButton(
          onPressed:
              setup.busy ||
                  status == PermissionStatus.granted ||
                  status == PermissionStatus.restricted ||
                  status == PermissionStatus.denied
              ? null
              : () => setup.refresh(kind),
          child: const Text('Request'),
        ),
      );
    }

    Widget picker(
      String category,
      PermissionStatus? access,
      Map<String, String> options,
    ) {
      final enabled =
          access == PermissionStatus.granted &&
          !setup.busy &&
          options.isNotEmpty;
      final hint = access != PermissionStatus.granted
          ? 'Permission required'
          : options.isEmpty
          ? 'None available'
          : 'Select a source';
      return ListTile(
        title: Text(category),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DropdownButton<String>(
              isExpanded: true,
              value: options.containsKey(setup.selection[category])
                  ? setup.selection[category]
                  : null,
              hint: Text(hint),
              items: [
                for (final item in options.entries)
                  DropdownMenuItem(
                    value: item.key,
                    child: Text(item.value, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: enabled
                  ? (id) {
                      if (id != null) setup.select(category, id);
                    }
                  : null,
            ),
            if (setup.disconnected.contains(category))
              const Text('Previous selection is no longer available.'),
          ],
        ),
      );
    }

    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListView(
            padding: const EdgeInsets.all(6),
            children: [
              permission('Camera access', PermissionKind.camera, p?.camera),
              permission(
                'Microphone access',
                PermissionKind.microphone,
                p?.microphone,
              ),
              permission(
                'Screen recording access',
                PermissionKind.screenRecording,
                p?.screenRecording,
              ),
              if (p?.screenRecording == PermissionStatus.notGranted ||
                  devices?.screenDiscoveryError != null)
                const Text(
                  'Enable FrameCast in System Settings → Privacy & Security → Screen Recording (or Screen & System Audio Recording). If access is enabled but sources remain unavailable, quit and reopen FrameCast.',
                ),
              const Divider(),
              picker('Camera', p?.camera, {
                for (final d in devices?.cameras ?? <CameraDevice>[])
                  d.id: d.name,
              }),
              picker('Microphone', p?.microphone, {
                for (final d in devices?.microphones ?? <MicrophoneDevice>[])
                  d.id: d.name,
              }),
              const Padding(
                padding: EdgeInsets.all(12),
                child: Text('Select one display or window'),
              ),
              picker('Display', p?.screenRecording, {
                for (final d in devices?.displays ?? <DisplayDevice>[])
                  d.id: d.name,
              }),
              picker('Window', p?.screenRecording, {
                for (final d in devices?.windows ?? <WindowDevice>[])
                  d.id: d.name,
              }),
              if (devices?.screenDiscoveryError case final message?)
                Text(message),
              if (setup.error case final message?) Text(message),
              OutlinedButton(
                onPressed: setup.busy ? null : () => setup.refresh(),
                child: Text(
                  setup.busy ? 'Checking devices…' : 'Refresh devices',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
