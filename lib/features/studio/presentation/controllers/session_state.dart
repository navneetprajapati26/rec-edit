import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'recording_controller.dart';

enum SessionState {
  idle('Idle'),
  preparing('Preparing'),
  previewing('Previewing'),
  recording('Recording'),
  finalizing('Finalizing'),
  playback('Playback'),
  editing('Editing'),
  exporting('Exporting'),
  failed('Failed');

  const SessionState(this.label);
  final String label;
}

final sessionStateProvider = Provider<SessionState>((ref) {
  final state = ref.watch(recordingProvider.select((r) => r.state));
  return SessionState.values.byName(state.name);
});
