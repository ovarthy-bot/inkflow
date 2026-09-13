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
    state = await repository.getAllNotes();
  }

  Future<void> addNote(Note note) async {
    final repository = ref.read(noteRepositoryProvider);
    await repository.saveNote(note);
    state = [...state, note];
  }

  Future<void> updateNote(Note note) async {
    final repository = ref.read(noteRepositoryProvider);
    await repository.saveNote(note);
    state = [
      for (final n in state)
        if (n.id == note.id) note else n,
    ];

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

  Future<void> deleteNote(String id) async {
    final repository = ref.read(noteRepositoryProvider);
    await repository.deleteNote(id);
    state = state.where((n) => n.id != id).toList();
  }
}

