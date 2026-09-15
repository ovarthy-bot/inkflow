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

  Future<List<InknoteModel>> getAllNotes() async {
    await init();
    final List<InknoteModel> notes = [];
    
    if (await _inknoteDir!.exists()) {
      final entities = _inknoteDir!.listSync();
      for (final entity in entities) {
        if (entity is File && entity.path.endsWith('.inknote')) {
          try {
            final note = await InknoteManager.unpackInknote(entity);
            notes.add(note);
          } catch (e) {
            // Log or ignore corrupted files
          }
        }
      }
    }
    return notes;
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
