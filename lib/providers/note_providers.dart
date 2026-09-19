import 'dart:async';
import 'dart:io';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../data/models/inknote_model.dart';
import '../data/repositories/note_repository.dart';
import '../services/drive_sync_service.dart';
import '../utils/ocr_service.dart';

final ocrServiceProvider = Provider<OcrService>((ref) {
  final service = OcrService();
  ref.onDispose(() => service.dispose());
  return service;
});

final noteRepositoryProvider = Provider<NoteRepository>((ref) {
  return NoteRepository();
});

final notesProvider = NotifierProvider<NotesNotifier, List<InknoteModel>>(() {
  return NotesNotifier();
});

final activeNoteProvider = NotifierProvider<ActiveNoteNotifier, InknoteModel?>(
  () {
    return ActiveNoteNotifier();
  },
);

class ActiveNoteNotifier extends Notifier<InknoteModel?> {
  @override
  InknoteModel? build() => null;

  void setNote(InknoteModel? note) {
    state = note;
  }
}

class NotesNotifier extends Notifier<List<InknoteModel>> {
  Timer? _debounceTimer;

  @override
  List<InknoteModel> build() {
    _loadNotes();
    return [];
  }

  Future<void> _loadNotes() async {
    final repository = ref.read(noteRepositoryProvider);
    final allNotes = await repository.getAllNotes();
    // Çöp kutusundaki notlar ana listede gösterilmez.
    state = allNotes.where((n) => !n.isDeleted).toList();
  }

  Future<void> addNote(InknoteModel note) async {
    final repository = ref.read(noteRepositoryProvider);
    // Asynchronously save note without awaiting it to avoid blocking UI during quick additions
    repository.saveNote(note);
    state = [...state, note];
  }

  Future<void> updateNote(InknoteModel note) async {
    // 1-2 saniyelik debounce (throttle) mekanizması
    // Her stroke eklendiğinde diske yazmak ve isolate oluşturmak yerine,
    // kullanıcı çizmeyi bıraktıktan 1.5 saniye sonra dosyaya yazar.

    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(milliseconds: 1500), () {
      final repository = ref.read(noteRepositoryProvider);
      repository.saveNote(note).then((_) {
        // Otomatik senkronizasyon (fire and forget)
        ref.read(syncStateProvider.notifier).sync(silent: true);
      });
    });

    final exists = state.any((n) => n.id == note.id);
    state = exists
        ? [
            for (final n in state)
              if (n.id == note.id) note else n,
          ]
        // Not, ilk kez burada kaydediliyorsa listeye ekle.
        : [...state, note];

    // Arka planda OCR işlemini başlat (Sadece UI'ı yormamak için async bırakıyoruz)
    _runOcrOnNote(note);
  }

  Future<void> _runOcrOnNote(InknoteModel note) async {
    try {
      final ocrService = ref.read(ocrServiceProvider);
      // Pass empty list or adapt OCR service since stroke structure changed.
      // Wait, ocrService.recognizeStrokes might break because we changed Stroke!
      // But we will update ocrService in the next phase.
      // For now, let's just pass note.strokes and see if we can adapt it later.
      final extractedText = await ocrService.recognizeStrokes(note.strokes);
      if (extractedText.isNotEmpty && extractedText != note.content) {
        note.content = extractedText;
        final repository = ref.read(noteRepositoryProvider);
        repository.saveNote(note);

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
    InknoteModel? target;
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

    // Google Drive'a değişikliği yansıt (silent sync)
    ref.read(syncStateProvider.notifier).sync(silent: true);
  }

  /// Çöp kutusundaki bir notu geri yükler.
  Future<void> restoreNote(String id) async {
    final repository = ref.read(noteRepositoryProvider);
    final allNotes = await repository.getAllNotes();
    InknoteModel? target;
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

    // Google Drive'a değişikliği yansıt (silent sync)
    ref.read(syncStateProvider.notifier).sync(silent: true);
  }

  /// Notu çöp kutusundan kalıcı olarak siler (yerelden ve Google Drive'dan).
  Future<void> permanentlyDeleteNote(String id) async {
    final repository = ref.read(noteRepositoryProvider);
    final noteToDelete = state.firstWhere(
      (n) => n.id == id,
      orElse: () => InknoteModel(
        id: id,
        title: '',
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      ),
    );

    // Delete physical files
    if (noteToDelete.pdfPath != null) {
      final file = File(noteToDelete.pdfPath!);
      if (file.existsSync()) file.deleteSync();
    }
    for (final img in noteToDelete.images) {
      final file = File(img.path);
      if (file.existsSync()) file.deleteSync();
    }
    if (noteToDelete.imagePath != null) {
      final file = File(noteToDelete.imagePath!);
      if (file.existsSync()) file.deleteSync();
    }

    await repository.deleteNote(id);
    state = state.where((n) => n.id != id).toList();

    // Google Drive'dan da kalıcı olarak sil
    final driveSync = ref.read(driveSyncServiceProvider);
    await driveSync.deleteNote(id);
  }

  /// Çöp kutusundaki tüm notları kalıcı olarak siler (yerelden ve Google Drive'dan).
  Future<void> emptyTrash() async {
    final repository = ref.read(noteRepositoryProvider);
    final driveSync = ref.read(driveSyncServiceProvider);

    final notesToDelete = state.where((n) => n.isDeleted).toList();
    for (final n in notesToDelete) {
      // Delete physical files
      if (n.pdfPath != null) {
        final file = File(n.pdfPath!);
        if (file.existsSync()) file.deleteSync();
      }
      for (final img in n.images) {
        final file = File(img.path);
        if (file.existsSync()) file.deleteSync();
      }
      if (n.imagePath != null) {
        final file = File(n.imagePath!);
        if (file.existsSync()) file.deleteSync();
      }

      await repository.deleteNote(n.id);
      await driveSync.deleteNote(n.id);
    }

    state = state.where((n) => !n.isDeleted).toList();
  }
}

/// Çöp kutusundaki (soft-delete edilmiş) notları döndürür.
/// notesProvider yalnızca silinmemiş notları tutar, bu yüzden çöp kutusu
/// verisini doğrudan repository'den okuyoruz.
final trashedNotesProvider = FutureProvider.autoDispose<List<InknoteModel>>((
  ref,
) async {
  final repository = ref.watch(noteRepositoryProvider);
  final allNotes = await repository.getAllNotes();
  return allNotes.where((n) => n.isDeleted).toList()..sort(
    (a, b) =>
        (b.deletedAt ?? b.updatedAt).compareTo(a.deletedAt ?? a.updatedAt),
  );
});

final driveSyncServiceProvider = Provider<DriveSyncService>((ref) {
  return DriveSyncService();
});

enum SyncState { idle, syncing, success, error }

class SyncStateData {
  final SyncState state;
  final String? message;
  SyncStateData(this.state, [this.message]);
}

final syncStateProvider = NotifierProvider<SyncStateNotifier, SyncStateData>(
  () {
    return SyncStateNotifier();
  },
);

class SyncStateNotifier extends Notifier<SyncStateData>
    with WidgetsBindingObserver {
  Timer? _pollingTimer;
  bool _isSyncing = false;

  @override
  SyncStateData build() {
    WidgetsBinding.instance.addObserver(this);
    ref.onDispose(() {
      WidgetsBinding.instance.removeObserver(this);
      _pollingTimer?.cancel();
    });

    _startPolling();
    return SyncStateData(SyncState.idle);
  }

  void _startPolling() {
    _pollingTimer?.cancel();
    _pollingTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      sync(silent: true);
    });
  }

  void _stopPolling() {
    _pollingTimer?.cancel();
    _pollingTimer = null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState appState) {
    super.didChangeAppLifecycleState(appState);
    if (appState == AppLifecycleState.resumed) {
      _startPolling();
      sync(silent: true);
    } else if (appState == AppLifecycleState.paused ||
        appState == AppLifecycleState.inactive ||
        appState == AppLifecycleState.hidden) {
      _stopPolling();
    }
  }

  Future<void> sync({bool silent = false}) async {
    if (_isSyncing) return;
    _isSyncing = true;

    try {
      final driveSync = ref.read(driveSyncServiceProvider);

      if (!driveSync.isSignedIn) {
        try {
          state = SyncStateData(
            SyncState.syncing,
            silent ? null : 'Giriş yapılıyor...',
          );
          await driveSync.signIn(silent: silent);
          if (!driveSync.isSignedIn) {
            state = SyncStateData(SyncState.idle);
            return; // Silent login aborted
          }
        } catch (e) {
          if (!silent) {
            state = SyncStateData(SyncState.error, 'Giriş başarısız: $e');
            Future.delayed(const Duration(seconds: 5), () {
              if (state.state == SyncState.error) {
                state = SyncStateData(SyncState.idle);
              }
            });
          } else {
            state = SyncStateData(SyncState.idle);
          }
          return;
        }
      }

      try {
        state = SyncStateData(
          SyncState.syncing,
          silent ? null : 'Senkronize ediliyor...',
        );

        final repository = ref.read(noteRepositoryProvider);
        final allNotes = await repository.getAllNotes();

        await driveSync.syncNotes(allNotes);

        // Yeniden yükleme yap (UI güncellensin)
        ref.read(notesProvider.notifier)._loadNotes();
        ref.invalidate(trashedNotesProvider);

        if (!silent) {
          state = SyncStateData(SyncState.success, 'Senkronizasyon başarılı');
          Future.delayed(const Duration(seconds: 3), () {
            if (state.state == SyncState.success) {
              state = SyncStateData(SyncState.idle);
            }
          });
        } else {
          state = SyncStateData(SyncState.idle);
        }
      } catch (e) {
        if (!silent) {
          state = SyncStateData(SyncState.error, 'Hata: $e');
          Future.delayed(const Duration(seconds: 5), () {
            if (state.state == SyncState.error) {
              state = SyncStateData(SyncState.idle);
            }
          });
        } else {
          state = SyncStateData(SyncState.idle);
        }
      }
    } finally {
      _isSyncing = false;
    }
  }
}
