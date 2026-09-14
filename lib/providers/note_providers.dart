import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../data/models/note_model.dart';
import '../data/repositories/note_repository.dart';
import '../utils/ocr_service.dart';

final ocrServiceProvider = Provider<OcrService>((ref) {
  final service = OcrService();
  ref.onDispose(() => service.dispose());
  return service;
});

final noteRepositoryProvider = Provider<NoteRepository>((ref) {
  return NoteRepository();
});

final notesProvider = NotifierProvider<NotesNotifier, List<Note>>(() {
  return NotesNotifier();
});

final activeNoteProvider = NotifierProvider<ActiveNoteNotifier, Note?>(() {
  return ActiveNoteNotifier();
});

class ActiveNoteNotifier extends Notifier<Note?> {
  @override
  Note? build() => null;
  
  void setNote(Note? note) {
    state = note;
  }
}

class NotesNotifier extends Notifier<List<Note>> {
  @override
  List<Note> build() {
    _loadNotes();
    return [];
  }

  Future<void> _loadNotes() async {
    final repository = ref.read(noteRepositoryProvider);
    final allNotes = await repository.getAllNotes();
    // Çöp kutusundaki notlar ana listede gösterilmez.
    state = allNotes.where((n) => !n.isDeleted).toList();
  }

  Future<void> addNote(Note note) async {
    final repository = ref.read(noteRepositoryProvider);
    await repository.saveNote(note);
    state = [...state, note];
  }

  Future<void> updateNote(Note note) async {
    final repository = ref.read(noteRepositoryProvider);
    await repository.saveNote(note);
    final exists = state.any((n) => n.id == note.id);
    state = exists
        ? [
            for (final n in state)
              if (n.id == note.id) note else n,
          ]
        // Not, ilk kez burada kaydediliyorsa (ör. boşken oluşturulup henüz
        // listeye eklenmemiş bir hızlı not) listeye ekle.
        : [...state, note];

    // Arka planda OCR işlemini başlat (Sadece UI'ı yormamak için async bırakıyoruz)
    _runOcrOnNote(note);
  }

  Future<void> _runOcrOnNote(Note note) async {
    try {
      final ocrService = ref.read(ocrServiceProvider);
      final extractedText = await ocrService.recognizeStrokes(note.strokes);
      if (extractedText.isNotEmpty && extractedText != note.content) {
        note.content = extractedText;
        final repository = ref.read(noteRepositoryProvider);
        await repository.saveNote(note);
        
        // State'i güncelle ki arama sonuçlarına yansısın
        state = [
          for (final n in state)
            if (n.id == note.id) note else n,
        ];
      }
    } catch (e) {
      print('Failed to run OCR: $e');
    }
  }

  /// Notu kalıcı olarak silmek yerine çöp kutusuna taşır (soft delete).
  Future<void> deleteNote(String id) async {
    final repository = ref.read(noteRepositoryProvider);
    Note? target;
    for (final n in state) {
      if (n.id == id) {
        target = n;
        break;
      }
    }
    if (target == null) return;

    target.isDeleted = true;
    target.deletedAt = DateTime.now();
    await repository.saveNote(target);

    // Çöp kutusuna taşınan not artık ana listede görünmemeli.
    state = state.where((n) => n.id != id).toList();
  }

  /// Çöp kutusundaki bir notu geri yükler.
  Future<void> restoreNote(String id) async {
    final repository = ref.read(noteRepositoryProvider);
    final allNotes = await repository.getAllNotes();
    Note? target;
    for (final n in allNotes) {
      if (n.id == id) {
        target = n;
        break;
      }
    }
    if (target == null) return;

    target.isDeleted = false;
    target.deletedAt = null;
    await repository.saveNote(target);
    state = [...state, target];
  }

  /// Notu çöp kutusundan kalıcı olarak siler.
  Future<void> permanentlyDeleteNote(String id) async {
    final repository = ref.read(noteRepositoryProvider);
    await repository.deleteNote(id);
    state = state.where((n) => n.id != id).toList();
  }
}

/// Çöp kutusundaki (soft-delete edilmiş) notları döndürür.
/// notesProvider yalnızca silinmemiş notları tutar, bu yüzden çöp kutusu
/// verisini doğrudan repository'den okuyoruz.
final trashedNotesProvider = FutureProvider.autoDispose<List<Note>>((ref) async {
  final repository = ref.watch(noteRepositoryProvider);
  final allNotes = await repository.getAllNotes();
  return allNotes.where((n) => n.isDeleted).toList()
    ..sort((a, b) => (b.deletedAt ?? b.lastModified).compareTo(a.deletedAt ?? a.lastModified));
});

