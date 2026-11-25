// Vardiya raporu "sonraki kelime" sözlüğünü üretir.
//
// Kullanım:
//   dart run scripts/build_shift_successors.dart [kaynak_dizin] [çıktı_dosyası]
//
// Varsayılanlar: kaynak_dizin = tool/shift_reports_corpus
//                çıktı_dosyası = assets/dictionary/shift_successors.json
//
// kaynak_dizin içindeki her ".md" dosyasının yalnızca "## Content" bölümü
// (imza/iletişim bilgisi hariç) okunur; bkz. ShiftSuccessorBuilder.
import 'dart:convert';
import 'dart:io';

import 'package:inkflow/services/suggestion/shift_successor_builder.dart';

Future<void> main(List<String> args) async {
  final corpusDir = Directory(
    args.isNotEmpty ? args[0] : 'tool/shift_reports_corpus',
  );
  final outputPath = args.length > 1
      ? args[1]
      : 'assets/dictionary/shift_successors.json';

  if (!corpusDir.existsSync()) {
    stderr.writeln('Kaynak dizin bulunamadı: ${corpusDir.path}');
    exitCode = 1;
    return;
  }

  final files =
      corpusDir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.toLowerCase().endsWith('.md'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));

  if (files.isEmpty) {
    stderr.writeln('Dizinde .md dosyası bulunamadı: ${corpusDir.path}');
    exitCode = 1;
    return;
  }

  final documents = <String>[];
  var skipped = 0;
  for (final file in files) {
    final raw = await file.readAsString();
    final content = ShiftSuccessorBuilder.extractContent(raw);
    if (content.isEmpty) {
      skipped++;
      continue;
    }
    documents.add(content);
  }

  final successors = ShiftSuccessorBuilder.buildSuccessors(documents);
  final json = ShiftSuccessorBuilder.toJson(successors);

  final outFile = File(outputPath);
  await outFile.create(recursive: true);
  await outFile.writeAsString(
    const JsonEncoder.withIndent('  ').convert(json),
  );

  stdout.writeln(
    '${documents.length}/${files.length} rapor işlendi'
    '${skipped > 0 ? " ($skipped dosyada \"## Content\" bulunamadı, atlandı)" : ""}, '
    '${successors.length} anahtar kelime için ardıl sözlük üretildi: '
    '$outputPath',
  );
}
