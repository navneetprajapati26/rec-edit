import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/platform/platform_selection.dart';
import '../../../../core/theme/desktop.dart';
import '../../../../generated/recorder.g.dart';
import '../../../phone_camera/presentation/controllers/phone_camera_controller.dart';
import '../../../phone_camera/presentation/widgets/pairing_dialog.dart';
import '../controllers/setup_controller.dart';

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
      onResume: () => ref.read(setupProvider.notifier).refresh(),
    );
  }

  @override
  void dispose() {
    lifecycle.dispose();
    super.dispose();
  }

  Future<void> _connectPhone() async {
    final camera = await showPairingDialog(context, ref);
    if (camera == null || !mounted) return;
    await ref.read(setupProvider.notifier).refresh();
    // Read the state after the refresh; an older copy has the old devices.
    if (!mounted || ref.read(setupProvider).inventory == null) return;
    ref.read(setupProvider.notifier).select('Camera', camera);
  }

  @override
  Widget build(BuildContext context) {
    final setup = ref.watch(setupProvider);
    final caps =
        ref.watch(platformCapabilitiesProvider).asData?.value ??
        ref.read(platformBundleProvider).capabilities;
    final phone = caps.phoneAsCamera
        ? ref.watch(
            phoneCameraProvider.select(
              (p) => (connected: p.connected, name: p.status.deviceName),
            ),
          )
        : null;
    if (caps.phoneAsCamera) {
      // A phone that leaves must also leave the camera list.
      ref.listen(phoneCameraProvider.select((p) => p.connected), (was, now) {
        if (was == true && !now) {
          ref.read(setupProvider.notifier).refresh();
        }
      });
    }
    final p = setup.permissions;
    final devices = setup.inventory;
    final screenHint = caps.isWeb
        ? 'Tap Request on Screen recording to pick a screen, window, or tab in your browser.'
        : caps.isAndroid
        ? 'Tap Request to grant Camera, Microphone, and Screen capture consent. A notification stays visible while recording.'
        : 'Enable RECedit in System Settings → Privacy & Security → Screen Recording. Reopen if needed.';

    Widget permissionTile(
      String label,
      IconData icon,
      PermissionKind kind,
      PermissionStatus? status,
    ) {
      final (pillLabel, pillColor) = switch (status) {
        PermissionStatus.granted => ('Granted', success),
        PermissionStatus.denied => ('Denied', recordRed),
        PermissionStatus.restricted => ('Restricted', warn),
        PermissionStatus.notDetermined => (
          'Required',
          Theme.of(context).colorScheme.onSurfaceVariant,
        ),
        PermissionStatus.notGranted => ('Tap Request', accent),
        null => ('Checking…', Theme.of(context).colorScheme.onSurfaceVariant),
      };
      final canRequest =
          !setup.busy &&
          status != PermissionStatus.granted &&
          status != PermissionStatus.restricted &&
          status != PermissionStatus.denied;

      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainer,
            borderRadius: radius,
            border: Border.all(
              color: status == PermissionStatus.granted
                  ? success.withValues(alpha: 0.3)
                  : Theme.of(context).colorScheme.outlineVariant,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: pillColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  icon,
                  size: 17,
                  color: Theme.of(context).colorScheme.legible(pillColor),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    StatusPill(label: pillLabel, color: pillColor),
                  ],
                ),
              ),
              if (canRequest)
                FilledButton(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(76, 34),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                  onPressed: () =>
                      ref.read(setupProvider.notifier).refresh(kind),
                  child: const Text('Request', style: TextStyle(fontSize: 12)),
                ),
            ],
          ),
        ),
      );
    }

    Widget pickerCard(
      String category,
      IconData icon,
      PermissionStatus? access,
      Map<String, String> options,
    ) {
      final enabled =
          access == PermissionStatus.granted &&
          !setup.busy &&
          options.isNotEmpty;
      final hint = access != PermissionStatus.granted
          ? 'Grant permission above'
          : options.isEmpty
          ? 'None available'
          : 'Select $category';

      return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainer,
            borderRadius: radius,
            border: Border.all(
              color: setup.selection.containsKey(category)
                  ? accent.withValues(alpha: 0.5)
                  : Theme.of(context).colorScheme.outlineVariant,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon, size: 15, color: accent),
                  const SizedBox(width: 6),
                  Text(
                    category,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  isExpanded: true,
                  value: options.containsKey(setup.selection[category])
                      ? setup.selection[category]
                      : null,
                  hint: Text(
                    hint,
                    style: TextStyle(
                      fontSize: 13,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  items: [
                    for (final item in options.entries)
                      DropdownMenuItem(
                        value: item.key,
                        child: Text(
                          item.value,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                  ],
                  onChanged: enabled
                      ? (id) {
                          if (id == null) return;
                          ref
                              .read(setupProvider.notifier)
                              .select(category, id);
                        }
                      : null,
                ),
              ),
              if (setup.disconnected.contains(category))
                Padding(
                  padding: EdgeInsets.only(bottom: 4),
                  child: Text(
                    'Previous selection disconnected.',
                    style: TextStyle(
                      fontSize: 11,
                      color: Theme.of(context).colorScheme.legible(warn),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    }

    return ColoredBox(
      color: Theme.of(context).colorScheme.surface,
      child: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          Padding(
            padding: EdgeInsets.only(bottom: 10),
            child: Text(
              'Permissions',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                letterSpacing: 0.4,
              ),
            ),
          ),
          permissionTile(
            'Camera access',
            Icons.videocam_rounded,
            PermissionKind.camera,
            p?.camera,
          ),
          permissionTile(
            'Microphone access',
            Icons.mic_rounded,
            PermissionKind.microphone,
            p?.microphone,
          ),
          permissionTile(
            'Screen recording access',
            Icons.screen_share_rounded,
            PermissionKind.screenRecording,
            p?.screenRecording,
          ),
          if (p?.screenRecording == PermissionStatus.notGranted ||
              devices?.screenDiscoveryError != null)
            Padding(
              padding: const EdgeInsets.only(top: 2, bottom: 10),
              child: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.secondaryContainer,
                  borderRadius: radius,
                  border: Border.all(color: accent.withValues(alpha: 0.3)),
                ),
                child: Text(
                  screenHint,
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onSurface,
                    height: 1.35,
                  ),
                ),
              ),
            ),
          Padding(
            padding: EdgeInsets.only(top: 10, bottom: 10),
            child: Text(
              'Sources',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                letterSpacing: 0.4,
              ),
            ),
          ),
          pickerCard(
            'Camera',
            Icons.videocam_outlined,
            // A connected phone needs no camera permission on this computer.
            phone?.connected ?? false ? PermissionStatus.granted : p?.camera,
            {
              for (final d in devices?.cameras ?? <CameraDevice>[])
                d.id: d.name,
            },
          ),
          if (phone != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: phone.connected
                          ? () => ref
                                .read(phoneCameraProvider.notifier)
                                .disconnect()
                          : _connectPhone,
                      icon: Icon(
                        phone.connected
                            ? Icons.phonelink_off_rounded
                            : Icons.qr_code_2_rounded,
                        size: 17,
                      ),
                      label: Text(
                        phone.connected
                            ? 'Disconnect ${phone.name ?? 'phone'}'
                            : 'Use phone as camera',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  if (phone.connected) const SwitchPhoneCameraButton(),
                ],
              ),
            ),
          if (phone == null)
            if (caps.disabledReasons['phoneAsCamera'] case final reason?)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(
                  reason,
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
          pickerCard('Microphone', Icons.mic_none_rounded, p?.microphone, {
            for (final d in devices?.microphones ?? <MicrophoneDevice>[])
              d.id: d.name,
          }),
          pickerCard(
            'Display',
            Icons.desktop_windows_rounded,
            p?.screenRecording,
            {
              for (final d in devices?.displays ?? <DisplayDevice>[])
                d.id: d.name,
            },
          ),
          if ((devices?.windows ?? const []).isNotEmpty)
            pickerCard('Window', Icons.web_asset_rounded, p?.screenRecording, {
              for (final d in devices?.windows ?? <WindowDevice>[])
                d.id: d.name,
            }),
          if (devices?.screenDiscoveryError case final msg?)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                msg,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.legible(warn),
                  fontSize: 12,
                ),
              ),
            ),
          if (setup.error case final msg?)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                msg,
                style: const TextStyle(color: recordRed, fontSize: 12),
              ),
            ),
          const SizedBox(height: 4),
          OutlinedButton.icon(
            onPressed: setup.busy
                ? null
                : () => ref.read(setupProvider.notifier).refresh(),
            icon: const Icon(Icons.refresh_rounded, size: 17),
            label: Text(setup.busy ? 'Checking devices…' : 'Refresh devices'),
          ),
        ],
      ),
    );
  }
}
