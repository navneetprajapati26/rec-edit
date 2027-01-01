import 'package:material_ui/material_ui.dart';

Widget tool(
  String label,
  IconData icon,
  VoidCallback? action, {
  Color? color,
}) => IconButton(
  tooltip: label,
  onPressed: action,
  constraints: const BoxConstraints.tightFor(width: 32, height: 32),
  padding: const EdgeInsets.all(4),
  visualDensity: VisualDensity.compact,
  icon: Icon(icon, size: 18, color: color),
);

Widget choices<T>(
  T? selected,
  Map<T, String> values,
  ValueChanged<T> pick, {
  String hint = 'Select',
}) => DropdownButtonHideUnderline(
  child: DropdownButton<T>(
    value: values.containsKey(selected) ? selected : null,
    hint: Text(hint),
    isExpanded: true,
    isDense: true,
    borderRadius: BorderRadius.circular(4),
    items: [
      for (final entry in values.entries)
        DropdownMenuItem(
          value: entry.key,
          child: Text(
            entry.value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
    ],
    onChanged: (v) {
      if (v != null) pick(v);
    },
  ),
);
