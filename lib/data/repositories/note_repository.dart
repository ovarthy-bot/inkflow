import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import '../models/inknote_model.dart';
import '../../services/inknote_manager.dart';

class NoteRepository {
  Directory? _inknoteDir;

  Future<void> init() async {
    if (_inknoteDir != null) return;
    final appDir = await getApplicationDocumentsDirectory();
    _inknoteDir = Directory(p.join(appDir.path, 'inknotes'));
    if (!await _inknoteDir!.exists()) {
      await _inknoteDir!.create(recursive: true);
    }
  }

  /// Tüm notları okur. Dosyalar sırayla değil, gruplar halinde paralel
  /// çözüldüğü için not sayısı arttıkça çok daha hızlıdır.
  Future<List<InknoteModel>> getAllNotes() async {
    await init();

    final files = <File>[];
    if (await _inknoteDir!.exists()) {
      for (final entity in _inknoteDir!.listSync()) {
        if (entity is File && entity.path.endsWith('.inknote')) {
          files.add(entity);
        }
      }
    }

    final notes = <InknoteModel>[];
    const chunkSize = 8;
    for (var i = 0; i < files.length; i += chunkSize) {
      final results = await Future.wait(
        files.skip(i).take(chunkSize).map((file) async {
          try {
            return await InknoteManager.unpackInknote(file);
          } catch (e) {
            // Log or ignore corrupted files
            return null;
          }
        }),
      );
      for (final note in results) {
        if (note != null) notes.add(note);
      }
    }
    return notes;
  }

  /// Tek bir notu okur; yoksa veya bozuksa null döner.
  Future<InknoteModel?> getNote(String id) async {
    await init();
    final file = File(p.join(_inknoteDir!.path, '$id.inknote'));
    if (!await file.exists()) return null;
    try {
      return await InknoteManager.unpackInknote(file);
    } catch (e) {
      return null;
    }
  }

  Future<void> saveNote(InknoteModel note) async {
    await init();
    // This is offloaded to an isolate in InknoteManager, so it won't block UI
    await InknoteManager.packInknote(note);
  }

  /// Notu kalıcı olarak siler
  Future<void> deleteNote(String id) async {
    await init();
    final file = File(p.join(_inknoteDir!.path, '$id.inknote'));
    if (await file.exists()) {
      await file.delete();
    }
  }
}
