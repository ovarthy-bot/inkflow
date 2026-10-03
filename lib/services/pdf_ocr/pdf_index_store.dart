
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../data/models/ocr_text_block.dart';
import 'pdf_ocr_models.dart';

class PdfIndexStore {
  static const int schemaVersion = 1;

  Future<Directory> _rootDirectory() async {
    final support = await getApplicationSupportDirectory();
    final root = Directory(p.join(support.path, 'ocr_index'));
    if (!await root.exists()) {
      await root.create(recursive: true);
    }
    return root;
  }

  Future<Directory> directoryForHash(String pdfHash) async {
    final root = await _rootDirectory();
    return Directory(p.join(root.path, pdfHash));
  }

  Future<File> manifestFile(String pdfHash) async {
    final dir = await directoryForHash(pdfHash);
    if (!await dir.exists()) await dir.create(recursive: true);
    return File(p.join(dir.path, 'manifest.json'));
  }

  Future<File> chunkFile(String pdfHash, int chunkIndex) async {
    final dir = await directoryForHash(pdfHash);
    if (!await dir.exists()) await dir.create(recursive: true);
    return File(
      p.join(dir.path, 'chunk_${chunkIndex.toString().padLeft(5, '0')}.jsonl'),
    );
  }

  Future<PdfIndexManifest?> readManifest(String pdfHash) async {
    try {
      final file = await manifestFile(pdfHash);
      if (!await file.exists()) return null;
      final data = jsonDecode(await file.readAsString());
      if (data is! Map<String, dynamic>) return null;
      final manifest = PdfIndexManifest.fromJson(data);
      if (manifest.schemaVersion != schemaVersion ||
          manifest.pdfHash != pdfHash ||
          manifest.chunkCount <= 0) {
        return null;
      }
      return manifest;
    } catch (_) {
      return null;
    }
  }

  Future<void> reset(String pdfHash) async {
    final dir = await directoryForHash(pdfHash);
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }

  Future<void> writeChunk(
    String pdfHash,
    int chunkIndex,
    Iterable<Map<String, dynamic>> blocks,
  ) async {
    final file = await chunkFile(pdfHash, chunkIndex);
    final tmp = File('${file.path}.tmp');
    final sink = tmp.openWrite();
    try {
      for (final block in blocks) {
        sink.writeln(jsonEncode(block));
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
    if (await file.exists()) await file.delete();
    await tmp.rename(file.path);
  }

  Stream<OcrTextBlock> readChunk(
    String pdfHash,
    int chunkIndex,
  ) async* {
    final file = await chunkFile(pdfHash, chunkIndex);
    if (!await file.exists()) return;

    final lines = file
        .openRead()
        .transform(utf8.decoder)
        .transform(const LineSplitter());

    await for (final line in lines) {
      if (line.trim().isEmpty) continue;
      try {
        final value = jsonDecode(line);
        if (value is Map<String, dynamic>) {
          yield OcrTextBlock.fromJson(value);
        }
      } catch (_) {
        // Bozuk tek satır bütün index'i bozmasın.
      }
    }
  }

  Future<void> writeManifest(PdfIndexManifest manifest) async {
    final file = await manifestFile(manifest.pdfHash);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(jsonEncode(manifest.toJson()));
    if (await file.exists()) await file.delete();
    await tmp.rename(file.path);
  }

  Future<File> exportJsonl(String pdfHash) async {
    final manifest = await readManifest(pdfHash);
    if (manifest == null) {
      throw StateError('Index manifest bulunamadı: $pdfHash');
    }

    final support = await getTemporaryDirectory();
    final file = File(
      p.join(
        support.path,
        'inkflow_ocr_${pdfHash}_${DateTime.now().microsecondsSinceEpoch}.jsonl',
      ),
    );

    final sink = file.openWrite();
    try {
      for (int chunk = 0; chunk < manifest.chunkCount; chunk++) {
        final source = await chunkFile(pdfHash, chunk);
        if (!await source.exists()) continue;

        final lines = source
            .openRead()
            .transform(utf8.decoder)
            .transform(const LineSplitter());
        await for (final line in lines) {
          if (line.trim().isNotEmpty) sink.writeln(line);
        }
      }
      await sink.flush();
    } finally {
      await sink.close();
    }

    return file;
  }

  Future<void> importJsonl(
    String pdfHash,
    File source, {
    required int pageCount,
    required int chunkSize,
    String sourceName = 'drive',
  }) async {
    await reset(pdfHash);

    final dir = await directoryForHash(pdfHash);
    if (!await dir.exists()) await dir.create(recursive: true);

    final sourceLines = source
        .openRead()
        .transform(utf8.decoder)
        .transform(const LineSplitter());

    final buffer = <Map<String, dynamic>>[];
    int chunkIndex = 0;
    int currentGroup = 0;

    Future<void> flushChunk() async {
      await writeChunk(pdfHash, chunkIndex++, buffer);
      buffer.clear();
    }

    await for (final line in sourceLines) {
      if (line.trim().isEmpty) continue;
      final decoded = jsonDecode(line);
      if (decoded is! Map<String, dynamic>) continue;

      final page = (decoded['page'] as num?)?.toInt() ?? 0;
      final group = page ~/ chunkSize;

      while (group > currentGroup) {
        await flushChunk();
        currentGroup++;
      }

      buffer.add(decoded);
    }

    while (currentGroup < (pageCount + chunkSize - 1) ~/ chunkSize - 1) {
      await flushChunk();
      currentGroup++;
    }
    await flushChunk();

    await writeManifest(
      PdfIndexManifest(
        schemaVersion: schemaVersion,
        pdfHash: pdfHash,
        source: sourceName,
        pageCount: pageCount,
        chunkSize: chunkSize,
        chunkCount: chunkIndex,
        createdAt: DateTime.now().toUtc(),
      ),
    );
  }
}
