import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../developer/presentation/controllers/developer_controller.dart';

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
  final state = ref.watch(developerControllerProvider.select((c) => c.state));
  return SessionState.values.byName(state.name);
});
