import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../generated/recorder.g.dart';
import '../developer/developer_controller.dart';
import '../developer/developer_panel.dart';
import '../setup/setup_controller.dart';
import '../setup/setup_screen.dart';
import 'session_state.dart';

String elapsed(int milliseconds) {
  final duration = Duration(milliseconds: milliseconds);
  String digits(int value) => value.toString().padLeft(2, '0');
  return '${digits(duration.inHours)}:${digits(duration.inMinutes % 60)}:${digits(duration.inSeconds % 60)}';
}

class StudioScreen extends ConsumerWidget {
  const StudioScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionStateProvider);
    final controller = ref.watch(developerControllerProvider);
    final setup = ref.watch(setupProvider);
    final config = setup.configuration;
    final locked = controller.changing;
    final recording = session == SessionState.recording;
    final playback = session == SessionState.playback;
    final idle = session == SessionState.idle;
    final previewing = session == SessionState.previewing;

    Future<void> configure() async {
      await Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => const SetupScreen()));
    }

    Widget action(String text, VoidCallback? callback) =>
        FilledButton(onPressed: locked ? null : callback, child: Text(text));

    return Scaffold(
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            Row(
              children: [
                Text(
                  'FrameCast',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const Spacer(),
                if (recording)
                  const Padding(
                    padding: EdgeInsets.only(right: 10),
                    child: Icon(
                      Icons.circle,
                      color: Colors.redAccent,
                      size: 14,
                    ),
                  ),
                Text('Session · ${session.label}'),
                if (recording || playback)
                  Text('   ${elapsed(controller.durationMs)}'),
                if (idle)
                  TextButton(
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder: (context) => const Dialog(
                        child: Padding(
                          padding: EdgeInsets.all(24),
                          child: SingleChildScrollView(child: DeveloperPanel()),
                        ),
                      ),
                    ),
                    child: const Text('Developer tools'),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Expanded(
              child: Center(
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: ColoredBox(
                    color: const Color(0xff0d1721),
                    child: Center(
                      child: switch (session) {
                        SessionState.playback => const SizedBox.expand(
                          child: AppKitView(viewType: 'framecast/player'),
                        ),
                        SessionState.recording || SessionState.previewing
                            when controller.textureId != null =>
                          SizedBox.expand(
                            child: Texture(textureId: controller.textureId!),
                          ),
                        SessionState.preparing ||
                        SessionState.finalizing => Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const CircularProgressIndicator(),
                            const SizedBox(height: 16),
                            Text(
                              session == SessionState.preparing
                                  ? 'Preparing camera and screen…'
                                  : 'Saving recording…',
                            ),
                          ],
                        ),
                        SessionState.failed => const Text(
                          'Recording session ended',
                        ),
                        _ => Text(
                          config == null
                              ? 'Select a camera, microphone and display or window in Media setup.'
                              : 'Ready to preview your ${config.kind.name} and camera.',
                        ),
                      },
                    ),
                  ),
                ),
              ),
            ),
            if (controller.problem case final message?)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  message,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.orangeAccent),
                ),
              ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (idle) ...[
                  OutlinedButton(
                    onPressed: locked ? null : configure,
                    child: const Text('Media setup'),
                  ),
                  action(
                    'Start preview',
                    config == null ? null : () => controller.preview(config),
                  ),
                ],
                if (recording || previewing) ...[
                  const Text('Mic'),
                  SizedBox(
                    width: 120,
                    child: LinearProgressIndicator(value: controller.level),
                  ),
                ],
                if (previewing) ...[
                  action('Stop preview', controller.stopPreview),
                  action('Start recording', controller.record),
                ],
                if (recording) action('Stop recording', controller.finish),
                if (session == SessionState.preparing && !locked)
                  action('Cancel', controller.stopPreview),
                if (playback) ...[
                  action(
                    'Play / Pause',
                    () => controller.player(PlayerCommand.toggle),
                  ),
                  action(
                    'Replay',
                    () => controller.player(PlayerCommand.replay),
                  ),
                  action(
                    'Reveal in Finder',
                    () => controller.player(PlayerCommand.reveal),
                  ),
                  action('Record new video', controller.reset),
                ],
                if (session == SessionState.failed) ...[
                  action('Return to setup', controller.reset),
                  action(
                    'Retry',
                    config == null
                        ? null
                        : () async {
                            await controller.reset();
                            if (controller.problem == null) {
                              await controller.preview(config);
                            }
                          },
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}
