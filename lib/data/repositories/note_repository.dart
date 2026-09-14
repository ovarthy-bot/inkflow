import 'package:hive_flutter/hive_flutter.dart';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import '../models/note_model.dart';

class NoteRepository {
  static const String _boxName = 'notes_box_v4';
  Box<Note>? _box;

  Future<void> init() async {
    if (_box != null && _box!.isOpen) return; // Already initialized

    try {
      _box = await Hive.openBox<Note>(_boxName);
    } catch (e) {
      // If box is corrupted, manually delete the files and retry
      try {
        await Hive.close(); // Release all locks
      } catch (_) {}

      try {
        final appDir = await getApplicationDocumentsDirectory();
        final hiveFile = File('${appDir.path}/$_boxName.hive');
        final lockFile = File('${appDir.path}/$_boxName.lock');
        if (await hiveFile.exists()) await hiveFile.delete();
        if (await lockFile.exists()) await lockFile.delete();
      } catch (_) {}

      // Re-register adapters after Hive.close()
      if (!Hive.isAdapterRegistered(0)) Hive.registerAdapter(NoteAdapter());
      if (!Hive.isAdapterRegistered(1)) Hive.registerAdapter(StrokeDataAdapter());
      if (!Hive.isAdapterRegistered(2)) Hive.registerAdapter(OffsetDataAdapter());
      if (!Hive.isAdapterRegistered(3)) Hive.registerAdapter(TextDataAdapter());

      _box = await Hive.openBox<Note>(_boxName);
    }
  }

  Future<List<Note>> getAllNotes() async {
    if (_box == null || !_box!.isOpen) await init();
    return _box!.values.toList();
  }

  Future<void> saveNote(Note note) async {
    if (_box == null || !_box!.isOpen) await init();
    await _box!.put(note.id, note);
  }

  /// Notu kalıcı olarak siler (çöp kutusundan da kaldırır).
  Future<void> deleteNote(String id) async {
    if (_box == null || !_box!.isOpen) await init();
    await _box!.delete(id);
  }
}
