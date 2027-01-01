// Generates the Pigeon code: fvm dart run tool/pigeon.dart
//
// Pigeon accepts one input file and no imports of its own, so this joins
// pigeons/recorder.dart and the models it imports, in import order, and runs Pigeon
// on the result. Line numbers in Pigeon errors refer to the joined file.
import 'dart:io';

import 'package:pigeon/pigeon.dart';

const contract = 'pigeons/recorder.dart';
const joined = '.dart_tool/pigeon/recorder.dart';
const pigeonImport = "import 'package:pigeon/pigeon.dart';";

final importLine = RegExp(r"^import '([^']+)';\n", multiLine: true);

Future<void> main() async {
  final source = File(contract).readAsStringSync();
  final models = [
    for (final match in importLine.allMatches(source))
      if (!match[1]!.startsWith('package:')) 'pigeons/${match[1]}',
  ];
  final missing = Directory('pigeons/models')
      .listSync(recursive: true)
      .whereType<File>()
      .map((file) => file.path.replaceAll(r'\', '/'))
      .where((path) => path.endsWith('.dart') && !models.contains(path));
  if (missing.isNotEmpty) {
    stderr.writeln('Import these in $contract: ${missing.join(', ')}');
    exitCode = 1;
    return;
  }

  String body(String text) => text.replaceAll(importLine, '').trim();
  File(joined)
    ..createSync(recursive: true)
    ..writeAsStringSync(
      [
        pigeonImport,
        for (final path in models) body(File(path).readAsStringSync()),
        body(source),
        '',
      ].join('\n\n'),
    );
  exitCode = await Pigeon.run(['--input', joined]);
}
