import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/desktop.dart';
import '../../../../core/widgets/controls.dart';
import '../../../../core/widgets/dialogs.dart';
import '../../../editor/domain/commands.dart' show mainSoundAsset;
import '../../../editor/domain/edit_model.dart';
import '../../../editor/presentation/controllers/editor_controller.dart';
import '../../domain/proposal.dart';

class SilencePanel extends StatefulWidget {
  const SilencePanel(this.e, {super.key});
  final EditorController e;
  @override
  State<SilencePanel> createState() => _SilencePanelState();
}

class _SilencePanelState extends State<SilencePanel> {
  Json config = SilenceRemovalService.settings({});
  @override
  Widget build(BuildContext context) {
    final e = widget.e, p = e.proposal, op = e.operation;
    final running = op?.state == 'running', waiting = op?.state == 'queued';
    final preview = e.previewEdit != null;
    final muted = TextStyle(
      fontSize: 12,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    // With clips one sound is analyzed, and a cut shortens the whole timeline.
    final heard = !e.isMultiClipProject
        ? null
        : e.assetById(
            p?.assetId ??
                op?.result?['assetId'] as String? ??
                mainSoundAsset(e.activeAudioClips, e.assets) ??
                '',
          );
    Future<void> run(Future<void> Function() action) async {
      try {
        await action();
      } catch (err) {
        if (context.mounted) message(context, err);
      }
    }

    final rows = (op?.result?['sections'] as List?) ?? [];
    Widget slider(String label, String key, int min, int max, int step) {
      final value = config[key] as int;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              Text(
                '$value ${key == "threshold" ? "dBFS" : "ms"}',
                style: timeStyle,
              ),
            ],
          ),
          Slider(
            value: value.toDouble(),
            min: min.toDouble(),
            max: max.toDouble(),
            divisions: (max - min) ~/ step,
            onChanged: (v) => setState(() => config[key] = v.round()),
          ),
        ],
      );
    }

    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: Column(
        children: [
          PanelBar(
            'Remove Silence',
            actions: [
              tool(
                'Close panel',
                Icons.close_rounded,
                e.transition
                    ? null
                    : () => run(() async {
                        if (preview) await e.preview(null);
                        e.cancelAnalysis();
                        e.showSilence = false;
                        e.refresh();
                      }),
              ),
            ],
          ),
          if (running) LinearProgressIndicator(value: op!.progress),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.all(14),
              itemCount: 1 + (p?.cuts.length ?? rows.length),
              itemBuilder: (_, i) {
                if (i > 0) {
                  final index = i - 1;
                  final r = p?.cuts[index] ?? rows[index]['editedCut'];
                  final included = p != null && !p.excluded.contains(index);
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.surfaceContainer,
                        borderRadius: radius,
                        border: Border.all(
                          color: included
                              ? accent.withValues(alpha: 0.45)
                              : Theme.of(context).colorScheme.outlineVariant,
                        ),
                      ),
                      child: Row(
                        children: [
                          if (p != null)
                            Checkbox(
                              value: included,
                              onChanged: e.blocked
                                  ? null
                                  : (v) {
                                      if (v == true) {
                                        p.excluded.remove(index);
                                      } else {
                                        p.excluded.add(index);
                                      }
                                      e.refresh();
                                    },
                            ),
                          Expanded(
                            child: Text(
                              '${timestamp(r[0], precise: true)} – ${timestamp(r[1], precise: true)}',
                              style: timeStyle,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          IconButton(
                            tooltip: 'Play section',
                            onPressed: e.blocked
                                ? null
                                : () => e.playSection(r[0], r[1]),
                            icon: const Icon(
                              Icons.play_arrow_rounded,
                              size: 18,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (heard != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Text(
                          'Listens to “${heard['label']}”. A cut removes that '
                          'time from every track. Times are timeline times.',
                          style: muted,
                        ),
                      ),
                    if (p == null && !running && !waiting) ...[
                      ModernCard(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                for (final mode in const [
                                  ('conservative', 'Conservative'),
                                  ('balanced', 'Balanced'),
                                  ('aggressive', 'Aggressive'),
                                ])
                                  ChoiceChip(
                                    label: Text(mode.$2),
                                    selected: config['mode'] == mode.$1,
                                    onSelected: (_) => setState(
                                      () => config =
                                          SilenceRemovalService.settings({
                                            'mode': mode.$1,
                                          }),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            slider('Threshold', 'threshold', -90, -10, 1),
                            slider(
                              'Minimum silence',
                              'minimum',
                              100,
                              6000,
                              100,
                            ),
                            slider('Before speech', 'before', 0, 1000, 50),
                            slider('After speech', 'after', 0, 1000, 50),
                            slider('Remaining pause', 'pause', 0, 2000, 50),
                            Material(
                              color: Colors.transparent,
                              child: SwitchListTile(
                                contentPadding: EdgeInsets.zero,
                                title: const Text(
                                  'Adaptive noise floor',
                                  style: TextStyle(fontSize: 13),
                                ),
                                value: config['adaptive'],
                                onChanged: (v) =>
                                    setState(() => config['adaptive'] = v),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        icon: const Icon(Icons.graphic_eq_rounded, size: 18),
                        onPressed: () => run(() async {
                          e.analyze(config);
                        }),
                        label: const Text('Analyze audio'),
                      ),
                    ],
                    if (waiting) ...[
                      Text(
                        'Waiting for another analysis to finish',
                        style: muted,
                      ),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.stop_rounded, size: 16),
                        onPressed: e.cancelAnalysis,
                        label: const Text('Cancel'),
                      ),
                    ],
                    if (running)
                      OutlinedButton.icon(
                        icon: const Icon(Icons.stop_rounded, size: 16),
                        onPressed: e.cancelAnalysis,
                        label: Text(
                          'Cancel · ${(op!.progress * 100).round()}%',
                        ),
                      ),
                    if (op?.state == 'cancelled')
                      Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: Text(
                          'Analysis cancelled',
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.legible(warn),
                          ),
                        ),
                      ),
                    if (op?.error != null)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text(
                          op!.error!,
                          style: const TextStyle(color: recordRed),
                        ),
                      ),
                    if (p != null) ...[
                      ModernCard(
                        color: Theme.of(context).colorScheme.secondaryContainer,
                        borderColor: accent.withValues(alpha: 0.4),
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${p.cuts.length - p.excluded.length} quiet cuts selected',
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 14,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${timestamp(p.base.duration, precise: true)} → ${timestamp(p.after, precise: true)}',
                              // Blue is too faint on the light selected color.
                              style: timeStyle.copyWith(
                                color:
                                    Theme.of(context).brightness ==
                                        Brightness.light
                                    ? Theme.of(context).colorScheme.onSurface
                                    : null,
                              ),
                            ),
                            const SizedBox(height: 4),
                            StatusPill(
                              label:
                                  'Save ${timestamp(p.base.duration - p.after, precise: true)}',
                              color: success,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        children: [
                          TextButton(
                            onPressed: e.blocked
                                ? null
                                : () {
                                    p.excluded.clear();
                                    e.refresh();
                                  },
                            child: const Text('Select all'),
                          ),
                          TextButton(
                            onPressed: e.blocked
                                ? null
                                : () {
                                    p.excluded.addAll(
                                      List.generate(p.cuts.length, (i) => i),
                                    );
                                    e.refresh();
                                  },
                            child: const Text('Deselect all'),
                          ),
                        ],
                      ),
                    ],
                  ],
                );
              },
            ),
          ),
          if (p != null)
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainer,
                border: Border(
                  top: BorderSide(
                    color: Theme.of(context).colorScheme.outlineVariant,
                  ),
                ),
              ),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  OutlinedButton(
                    onPressed: e.transition || p.after == p.base.duration
                        ? null
                        : () => run(() => e.preview(preview ? null : p)),
                    child: Text(preview ? 'Restore' : 'Preview'),
                  ),
                  FilledButton(
                    onPressed: e.transition || p.after == p.base.duration
                        ? null
                        : () => run(() => e.accept(p)),
                    child: const Text('Apply selected'),
                  ),
                  TextButton(
                    onPressed: e.transition
                        ? null
                        : () => run(() async {
                            if (preview) await e.preview(null);
                            e.operation = null;
                            e.present(null);
                          }),
                    child: const Text('Cancel proposal'),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
