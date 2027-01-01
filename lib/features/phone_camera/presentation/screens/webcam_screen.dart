import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/desktop.dart';
import '../../../../generated/recorder.g.dart';
import '../controllers/phone_camera_controller.dart' show errorText;

/// The phone's side: scan the laptop's code, then send the camera to it.
class WebcamScreen extends StatefulWidget {
  WebcamScreen({super.key, WebcamApi? api}) : api = api ?? WebcamApi();
  final WebcamApi api;

  @override
  State<WebcamScreen> createState() => _WebcamScreenState();
}

class _WebcamScreenState extends State<WebcamScreen> implements WebcamEvents {
  WebcamStatus? status;

  @override
  void initState() {
    super.initState();
    WebcamEvents.setUp(this);
    // The preview is fixed to the phone. The picture sent to the laptop still
    // follows how the phone is held.
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    start();
  }

  @override
  void dispose() {
    WebcamEvents.setUp(null);
    unawaited(widget.api.stopWebcam().catchError((_) {}));
    SystemChrome.setPreferredOrientations([]);
    super.dispose();
  }

  @override
  void onWebcamChanged(WebcamStatus status) {
    if (mounted) setState(() => this.status = status);
  }

  Future<void> start() async {
    setState(() => status = null);
    try {
      onWebcamChanged(await widget.api.startWebcam());
    } catch (e) {
      onWebcamChanged(
        WebcamStatus(
          state: WebcamState.failed,
          width: 720,
          height: 1280,
          message: errorText(e),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = status;
    final state = now?.state;
    final (title, detail) = switch (state) {
      null => ('Starting the camera…', null),
      WebcamState.scanning => (
        'Scan the code on your laptop',
        'In RECedit on the laptop, open Media setup and choose '
            'Use phone as camera.',
      ),
      WebcamState.connecting => ('Connecting…', null),
      WebcamState.sending => (
        'Sending to ${now?.laptopName ?? 'your laptop'}',
        'You can turn the screen off. Hold the phone sideways for a wide '
            'picture.',
      ),
      WebcamState.reconnecting => (
        'Reconnecting to ${now?.laptopName ?? 'your laptop'}…',
        'The Wi-Fi dropped. Keep RECedit open on the laptop. You do not need '
            'to scan again.',
      ),
      WebcamState.failed => ('Not connected', now?.message),
      WebcamState.idle => ('Your camera is off', null),
    };
    final sending = state == WebcamState.sending;
    final canSwitch =
        now?.canSwitch == true && (sending || state == WebcamState.scanning);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Use as webcam'),
        actions: [
          if (canSwitch)
            IconButton(
              tooltip: 'Switch camera',
              onPressed: () => unawaited(widget.api.switchCamera()),
              icon: const Icon(Icons.cameraswitch_outlined),
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ColoredBox(
                color: Colors.black,
                child: Center(
                  child: now?.textureId == null
                      ? Icon(
                          Icons.videocam_off_outlined,
                          size: 56,
                          color: Colors.white.withValues(alpha: 0.4),
                        )
                      : AspectRatio(
                          aspectRatio: now!.width / now.height,
                          child: Texture(textureId: now.textureId!),
                        ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  Semantics(
                    liveRegion: true,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (sending) ...[
                          const Icon(
                            Icons.fiber_manual_record,
                            color: recordRed,
                            size: 14,
                          ),
                          const SizedBox(width: 8),
                        ],
                        Flexible(
                          child: Text(
                            title,
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (detail != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      detail,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.4,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  if (sending || state == WebcamState.reconnecting) ...[
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: () => unawaited(widget.api.stopWebcam()),
                      icon: const Icon(Icons.stop_rounded),
                      label: const Text('Stop'),
                    ),
                  ] else if (state == WebcamState.failed ||
                      state == WebcamState.idle) ...[
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: start,
                      icon: const Icon(Icons.qr_code_scanner_rounded),
                      label: const Text('Scan a code'),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
