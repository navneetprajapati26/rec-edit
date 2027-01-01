import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/widgets/dialogs.dart';
import '../../../../generated/recorder.g.dart';
import '../../../editor/presentation/controllers/editor_controller.dart'
    show errorText;
import '../controllers/youtube_controller.dart';

const youTubeVisibilities = {
  YouTubeVisibility.onlyMe: 'Private · only you',
  YouTubeVisibility.unlisted: 'Unlisted · anyone with the link',
  YouTubeVisibility.everyone: 'Public · everyone',
  YouTubeVisibility.scheduled: 'Scheduled · public at a chosen time',
};

/// "Sat, Jan 2, 2027, 6:00 PM", in this device's time.
String youTubeTime(BuildContext context, int ms) {
  final time = DateTime.fromMillisecondsSinceEpoch(ms);
  final words = MaterialLocalizations.of(context);
  return '${words.formatMediumDate(time)}, ${time.year}, '
      '${TimeOfDay.fromDateTime(time).format(context)}';
}

Future<DateTime?> askPublishTime(BuildContext context, DateTime current) async {
  final now = DateTime.now();
  final last = DateTime(now.year + 2, now.month, now.day);
  final day = await showDatePicker(
    context: context,
    initialDate: current.isBefore(now)
        ? now
        : current.isAfter(last)
        ? last
        : current,
    firstDate: now,
    lastDate: last,
  );
  if (day == null || !context.mounted) return null;
  final time = await showTimePicker(
    context: context,
    initialTime: TimeOfDay.fromDateTime(current),
  );
  if (time == null) return null;
  return DateTime(day.year, day.month, day.day, time.hour, time.minute);
}

/// Asks for a new time for a scheduled video and gives it to YouTube.
Future<void> changePublishTime(
  BuildContext context,
  WidgetRef ref,
  String videoId,
  int currentMs,
) async {
  final api = ref.read(youTubeApiProvider);
  try {
    final account = await api.youTubeAccount();
    if (!context.mounted) return;
    if (!account.canEdit) {
      message(
        context,
        'RECedit may not change videos yet. Open Settings → YouTube, press '
        'Connect again and tick every box.',
      );
      return;
    }
    final time = await askPublishTime(
      context,
      DateTime.fromMillisecondsSinceEpoch(currentMs),
    );
    if (time == null || !context.mounted) return;
    await api.setYouTubePublishTime(videoId, time.millisecondsSinceEpoch);
    if (!context.mounted) return;
    ref.invalidate(youTubeChannelProvider);
    ref.invalidate(youTubeLinkProvider);
    message(
      context,
      'Public from ${youTubeTime(context, time.millisecondsSinceEpoch)}',
    );
  } catch (error) {
    if (context.mounted) {
      message(context, errorText(error, 'The time was not changed.'));
    }
  }
}
