import 'package:material_ui/material_ui.dart';

import '../theme/desktop.dart';

/// The button belongs to the first step. Without [open] there is none.
typedef GuidePart = ({
  String title,
  VoidCallback? open,
  String button,
  List<String> steps,
});

/// Numbered steps for connecting an account, with answers for what can go wrong.
class SetupGuide extends StatelessWidget {
  const SetupGuide({
    required this.intro,
    required this.parts,
    required this.problems,
    required this.note,
    super.key,
  });
  final String intro;
  final List<GuidePart> parts;
  final List<(String problem, String answer)> problems;
  final String note;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final muted = TextStyle(
      fontSize: 13,
      height: 1.45,
      color: colors.onSurfaceVariant,
    );
    const heading = TextStyle(fontWeight: FontWeight.w600, fontSize: 14);

    Widget step(int number, String text) => Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 22,
            height: 22,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: colors.surfaceContainerHigh,
              shape: BoxShape.circle,
            ),
            child: Text('$number', style: const TextStyle(fontSize: 11)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(fontSize: 13, height: 1.5),
            ),
          ),
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(intro, style: muted),
        for (final part in parts) ...[
          const SizedBox(height: 14),
          ModernCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(part.title, style: heading),
                const SizedBox(height: 12),
                for (final (index, text) in part.steps.indexed) ...[
                  step(index + 1, text),
                  if (part.open case final open? when index == 0)
                    Padding(
                      padding: const EdgeInsets.only(left: 32, bottom: 12),
                      child: OutlinedButton.icon(
                        onPressed: open,
                        icon: const Icon(Icons.open_in_new_rounded, size: 15),
                        label: Text(part.button),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ],
        const SizedBox(height: 14),
        ModernCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('If something goes wrong', style: heading),
              for (final (problem, answer) in problems) ...[
                const SizedBox(height: 12),
                Text(problem, style: const TextStyle(fontSize: 13)),
                const SizedBox(height: 2),
                Text(answer, style: muted),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),
        Text(note, style: muted),
      ],
    );
  }
}
