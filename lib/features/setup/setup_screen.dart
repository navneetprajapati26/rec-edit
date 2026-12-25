import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/platform/platform_selection.dart';
import '../../generated/recorder.g.dart';
import '../library/workspace.dart';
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
      onResume: () {
        final setup = ref.read(setupProvider);
        if (!setup.busy) setup.refresh();
      },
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
    final caps = ref.watch(platformCapabilitiesProvider).asData?.value ??
        ref.read(platformBundleProvider).capabilities;
    final p = setup.permissions;
    final devices = setup.inventory;
    final screenHint = caps.isWeb
        ? 'Tap Request on Screen recording to pick a screen, window, or tab in your browser.'
        : caps.isAndroid
        ? 'Tap Request to grant Camera, Microphone, and Screen capture consent. A notification stays visible while recording.'
        : 'Enable FrameCast in System Settings → Privacy & Security → Screen Recording. Reopen if needed.';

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
        PermissionStatus.notDetermined => ('Required', muted),
        PermissionStatus.notGranted => ('Tap Request', accent),
        null => ('Checking…', muted),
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
            color: secondary,
            borderRadius: radius,
            border: Border.all(
              color: status == PermissionStatus.granted
                  ? success.withValues(alpha: 0.3)
                  : line,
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
                child: Icon(icon, size: 17, color: pillColor),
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
                  onPressed: () => setup.refresh(kind),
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
            color: secondary,
            borderRadius: radius,
            border: Border.all(
              color: setup.selection.containsKey(category)
                  ? accent.withValues(alpha: 0.5)
                  : line,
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
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: muted,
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
                    style: const TextStyle(fontSize: 13, color: muted),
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
                          if (id != null) setup.select(category, id);
                        }
                      : null,
                ),
              ),
              if (setup.disconnected.contains(category))
                const Padding(
                  padding: EdgeInsets.only(bottom: 4),
                  child: Text(
                    'Previous selection disconnected.',
                    style: TextStyle(fontSize: 11, color: warn),
                  ),
                ),
            ],
          ),
        ),
      );
    }

    return ColoredBox(
      color: panel,
      child: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          const Padding(
            padding: EdgeInsets.only(bottom: 10),
            child: Text(
              'Permissions',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: muted,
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
                  color: accentSoft,
                  borderRadius: radius,
                  border: Border.all(color: accent.withValues(alpha: 0.3)),
                ),
                child: Text(
                  screenHint,
                  style: const TextStyle(
                    fontSize: 12,
                    color: textPrimary,
                    height: 1.35,
                  ),
                ),
              ),
            ),
          const Padding(
            padding: EdgeInsets.only(top: 10, bottom: 10),
            child: Text(
              'Sources',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: muted,
                letterSpacing: 0.4,
              ),
            ),
          ),
          pickerCard('Camera', Icons.videocam_outlined, p?.camera, {
            for (final d in devices?.cameras ?? <CameraDevice>[]) d.id: d.name,
          }),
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
            pickerCard(
              'Window',
              Icons.web_asset_rounded,
              p?.screenRecording,
              {
                for (final d in devices?.windows ?? <WindowDevice>[])
                  d.id: d.name,
              },
            ),
          if (devices?.screenDiscoveryError case final msg?)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                msg,
                style: const TextStyle(color: warn, fontSize: 12),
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
            onPressed: setup.busy ? null : () => setup.refresh(),
            icon: const Icon(Icons.refresh_rounded, size: 17),
            label: Text(setup.busy ? 'Checking devices…' : 'Refresh devices'),
          ),
        ],
      ),
    );
  }
}
