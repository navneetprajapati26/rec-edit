import 'package:material_ui/material_ui.dart';

import '../editor/edit_model.dart';
import '../editor/editor_controller.dart';
import '../library/workspace.dart';
import 'proposal.dart';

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
    final running = op?.state == 'running', preview = e.previewEdit != null;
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
          Text('$label   $value ${key == "threshold" ? "dBFS" : "ms"}'),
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

    return SizedBox(
      width: 312,
      child: Material(
        color: panel,
        child: Column(
          children: [
            Row(
              children: [
                const SizedBox(width: 14),
                const Text('Remove Silence'),
                const Spacer(),
                tool(
                  'Close panel',
                  Icons.close,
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
                padding: const EdgeInsets.all(12),
                itemCount: 1 + (p?.cuts.length ?? rows.length),
                itemBuilder: (_, i) {
                  if (i > 0) {
                    final index = i - 1;
                    final r = p?.cuts[index] ?? rows[index]['editedCut'];
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: p == null
                          ? null
                          : Checkbox(
                              value: !p.excluded.contains(index),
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
                      title: Text(
                        '${timestamp(r[0], precise: true)}\n${timestamp(r[1], precise: true)}',
                        style: const TextStyle(fontSize: 12),
                      ),
                      trailing: tool(
                        'Play section',
                        Icons.play_arrow,
                        e.blocked ? null : () => e.playSection(r[0], r[1]),
                      ),
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (p == null && !running) ...[
                        choices<String>(
                          config['mode'],
                          const {
                            'conservative': 'Conservative',
                            'balanced': 'Balanced',
                            'aggressive': 'Aggressive',
                          },
                          (v) => setState(
                            () => config = SilenceRemovalService.settings({
                              'mode': v,
                            }),
                          ),
                        ),
                        slider('Threshold', 'threshold', -90, -10, 1),
                        slider('Minimum silence', 'minimum', 100, 6000, 100),
                        slider('Before speech', 'before', 0, 1000, 50),
                        slider('After speech', 'after', 0, 1000, 50),
                        slider('Remaining pause', 'pause', 0, 2000, 50),
                        SwitchListTile(
                          title: const Text('Adaptive floor'),
                          value: config['adaptive'],
                          onChanged: (v) =>
                              setState(() => config['adaptive'] = v),
                        ),
                        FilledButton(
                          onPressed: () => run(() async {
                            e.analyze(config);
                          }),
                          child: const Text('Analyze'),
                        ),
                      ],
                      if (running)
                        TextButton(
                          onPressed: e.cancelAnalysis,
                          child: Text(
                            'Cancel · ${(op!.progress * 100).round()}%',
                          ),
                        ),
                      if (op?.state == 'cancelled')
                        const Text('Analysis cancelled'),
                      if (op?.error != null) Text(op!.error!),
                      if (op?.result != null)
                        Text('${rows.length} quiet sections'),
                      if (p != null) ...[
                        Text(
                          '${p.cuts.length - p.excluded.length} selected · ${p.settings['mode']}',
                        ),
                        Text(
                          '${timestamp(p.base.duration, precise: true)} → ${timestamp(p.after, precise: true)}',
                        ),
                        Text(
                          'Save ${timestamp(p.base.duration - p.after, precise: true)}',
                          style: const TextStyle(color: accent),
                        ),
                        Wrap(
                          children: [
                            for (final all in [true, false])
                              TextButton(
                                onPressed: e.blocked
                                    ? null
                                    : () {
                                        p.excluded.clear();
                                        if (!all) {
                                          p.excluded.addAll(
                                            List.generate(
                                              p.cuts.length,
                                              (i) => i,
                                            ),
                                          );
                                        }
                                        e.refresh();
                                      },
                                child: Text(
                                  all ? 'Select all' : 'Deselect all',
                                ),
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
              Wrap(
                children: [
                  TextButton(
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
          ],
        ),
      ),
    );
  }
}
