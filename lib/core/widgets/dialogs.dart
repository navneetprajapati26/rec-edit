import 'package:material_ui/material_ui.dart';

void message(BuildContext context, Object error) {
  if (context.mounted) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(error.toString())));
  }
}

Future<String?> askName(
  BuildContext context,
  String title,
  String initial,
) async {
  var name = initial;
  return showDialog<String>(
    context: context,
    builder: (context) {
      void submit() {
        if (name.trim().isNotEmpty) Navigator.pop(context, name.trim());
      }

      return AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 340,
          child: TextFormField(
            autofocus: true,
            initialValue: initial,
            onChanged: (v) => name = v,
            onFieldSubmitted: (_) => submit(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(onPressed: submit, child: const Text('Save')),
        ],
      );
    },
  );
}
