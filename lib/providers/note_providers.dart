import 'dart:async';
import 'dart:io';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import '../data/models/inknote_model.dart';
import '../data/repositories/note_repository.dart';
import '../services/drive_sync_service.dart';
import '../services/inknote_manager.dart';
import '../utils/ocr_service.dart';
import '../services/pdf_ocr/drive_ocr_cache_repository.dart';
import '../services/pdf_ocr/pdf_hash_service.dart';
import '../services/pdf_ocr/pdf_ocr_pipeline.dart';
import '../services/audio/audio_recorder_service.dart';
import '../services/audio/transcription_service.dart';
import '../services/reminder_service.dart';
import '../services/math_recognition_service.dart';
import '../services/myscript_windows_backend.dart';
import '../services/myscript_android_backend.dart';

final ocrServiceProvider = Provider<OcrService>((ref) {
  final service = OcrService();
  ref.onDispose(() => service.dispose());
  return service;
});

// Windows: windows/myscript_helper/ (.NET Framework 4.8.1 konsol yardımcı
// işlemi) üzerinden; Android: MyScriptMathEngine.kt (MethodChannel) üzerinden
// gerçek MyScript iink tanıması. İkisi de aynı doğrulanmış mimariyi kullanır
// ("Raw Content" + SetItemsType("Math") + konfigürasyon enjeksiyonu, bkz.
// proje hafızası: myscript_iink_windows_integration). Diğer platformlarda
// UnavailableMathBackend'e düşülür -- açık bir hata fırlatır ki UI anlamlı
// bir mesaj gösterebilsin.
final mathRecognitionServiceProvider = Provider<MathRecognitionService>((ref) {
  final MathRecognizerBackend? backend = Platform.isWindows
      ? MyScriptWindowsBackend()
      : Platform.isAndroid
      ? MyScriptAndroidBackend()
      : null;
  final service = MathRecognitionService(backend: backend);
  ref.onDispose(() => service.dispose());
  return service;
});

final audioRecorderServiceProvider = Provider<AudioRecorderService>((ref) {
  final service = AudioRecorderService();
  ref.onDispose(() => service.dispose());
  return service;
});

final transcriptionServiceProvider = Provider<TranscriptionService>((ref) {
  return TranscriptionService();
});

final pdfOcrCacheRepositoryProvider = Provider<DriveOcrCacheRepository>((ref) {
  return DriveOcrCacheRepository(ref.read(driveSyncServiceProvider));
});

final pdfTextIndexServiceProvider = Provider<PdfTextIndexService>((ref) {
  final service = PdfTextIndexService(
    driveCache: ref.read(pdfOcrCacheRepositoryProvider),
  );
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

/// Okuma modu (bkz. plan: "Reading mode"): true ise CanvasWidget hiçbir
/// bloğun düzenlenmesine/çizim yapılmasına izin vermez, sadece pan/zoom
/// çalışır. Not verisine YAZILMAZ — oturum içi, geçici bir görünüm anahtarı;
/// CanvasScreen'in app bar'ındaki düğme tarafından değiştirilir.
final canvasReadOnlyProvider = NotifierProvider<CanvasReadOnlyNotifier, bool>(
  CanvasReadOnlyNotifier.new,
);

class CanvasReadOnlyNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void toggle() => state = !state;
}

/// CanvasScreen'in (AppBar'daki üç-nokta menüsü "Ara" seçeneği) arama modunu
/// CanvasWidget içinde açabilmesi için (bkz. canvasReadOnlyProvider ile aynı
/// cross-widget tetikleme deseni) — sayaç her [request] çağrısında artar,
/// CanvasWidget bu değişikliği dinleyip kendi yerel arama durumunu açar.
final canvasSearchRequestProvider =
    NotifierProvider<CanvasSearchRequestNotifier, int>(
      CanvasSearchRequestNotifier.new,
    );

class CanvasSearchRequestNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void request() => state++;
}

class NotesNotifier extends Notifier<List<InknoteModel>> {
  static const Duration _saveDelay = Duration(milliseconds: 1500);

  // Her not için ayrı debounce: iki not art arda değiştiğinde biri kaybolmaz.
  final Map<String, Timer> _saveTimers = {};
  final Map<String, InknoteModel> _pendingSaves = {};

  @override
  List<InknoteModel> build() {
    ref.onDispose(() {
      for (final timer in _saveTimers.values) {
        timer.cancel();
      }
      _saveTimers.clear();
    });
    _loadNotes();
    return [];
  }

  Future<void> _loadNotes() async {
    final repository = ref.read(noteRepositoryProvider);
    final allNotes = await repository.getAllNotes();
    // Çöp kutusundaki notlar ana listede gösterilmez.
    state = allNotes.where((n) => !n.isDeleted).toList();

    // 30 günden eski çöp notlarını temizle
    _cleanUpTrash(allNotes.where((n) => n.isDeleted).toList());
  }

  Future<void> _cleanUpTrash(List<InknoteModel> trashed) async {
    final now = DateTime.now();
    final toDelete = <String>[];
    for (final note in trashed) {
      if (note.deletedAt != null) {
        if (now.difference(note.deletedAt!).inDays >= 30) {
          toDelete.add(note.id);
        }
      } else {
        if (now.difference(note.updatedAt).inDays >= 30) {
          toDelete.add(note.id);
        }
      }
    }

    if (toDelete.isNotEmpty) {
      await permanentlyDeleteMany(toDelete);
    }
  }

  /// Notu diske yazar, Drive için "değişti" olarak işaretler ve hızlı bir
  /// senkronizasyon ister.
  Future<void> _persist(InknoteModel note) async {
    final repository = ref.read(noteRepositoryProvider);
    await repository.saveNote(note);
    await ref.read(driveSyncServiceProvider).markDirty(note.id);
    ref.read(syncStateProvider.notifier).requestSync();
  }

  void _persistInBackground(InknoteModel note) {
    _persist(note).catchError((Object e) {
      debugPrint('Not kaydedilemedi (${note.id}): $e');
    });
  }

  void _scheduleSave(InknoteModel note) {
    _pendingSaves[note.id] = note;
    _saveTimers[note.id]?.cancel();
    _saveTimers[note.id] = Timer(_saveDelay, () => _flushNote(note.id));
  }

  Future<void> _flushNote(String id) async {
    _saveTimers.remove(id)?.cancel();
    final note = _pendingSaves.remove(id);
    if (note == null) return;
    try {
      await _persist(note);
    } catch (e) {
      debugPrint('Not kaydedilemedi ($id): $e');
    }
  }

  /// Bekleyen (debounce süresi dolmamış) kayıtları hemen yazar. Uygulama arka
  /// plana giderken çağrılır.
  Future<void> flushPending() async {
    final ids = _pendingSaves.keys.toList();
    await Future.wait(ids.map(_flushNote));
  }

  Future<void> addNote(InknoteModel note) async {
    // Asynchronously save note without awaiting it to avoid blocking UI during quick additions
    _persistInBackground(note);
    state = [...state, note];
  }

  Future<void> updateNote(InknoteModel note) async {
    // 1-2 saniyelik debounce (throttle) mekanizması
    // Her stroke eklendiğinde diske yazmak ve isolate oluşturmak yerine,
    // kullanıcı çizmeyi bıraktıktan 1.5 saniye sonra dosyaya yazar.
    _scheduleSave(note);
    ref.read(syncStateProvider.notifier).noteActivity();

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

  /// Yalnızca etiketleri günceller. [updateNote]'tan farklı olarak OCR
  /// yeniden çalıştırılmaz; etiket değişikliği metni etkilemez.
  void updateTags(InknoteModel note, List<String> tagIds) {
    note.tags = tagIds;
    _scheduleSave(note);
    ref.read(syncStateProvider.notifier).noteActivity();

    final exists = state.any((n) => n.id == note.id);
    state = exists
        ? [
            for (final n in state)
              if (n.id == note.id) note else n,
          ]
        : [...state, note];
  }

  /// Notu bir klasöre taşır; [folderId] null ise not klasörsüz kalır.
  /// [updateTags] ile aynı desen: OCR çalıştırılmaz, kayıt debounce'a katılır.
  void moveToFolder(InknoteModel note, String? folderId) {
    if (note.folderId == folderId) return;
    note.folderId = folderId;
    _scheduleSave(note);
    ref.read(syncStateProvider.notifier).noteActivity();

    final exists = state.any((n) => n.id == note.id);
    state = exists
        ? [
            for (final n in state)
              if (n.id == note.id) note else n,
          ]
        : [...state, note];
  }

  Future<void> _runOcrOnNote(InknoteModel note) async {
    try {
      final ocrService = ref.read(ocrServiceProvider);
      final extractedText = await ocrService.recognizeStrokes(note.strokes);
      if (extractedText.isNotEmpty && extractedText != note.content) {
        note.content = extractedText;
        // Aynı debounce'a katılır: çizimle birlikte tek yükleme yapılır.
        _scheduleSave(note);

        // State'i güncelle ki arama sonuçlarına yansısın
        state = [
          for (final n in state)
            if (n.id == note.id) note else n,
        ];
      }
    } catch (e) {
      debugPrint('Failed to run OCR: $e');
    }
  }

  /// Notu kalıcı olarak silmek yerine çöp kutusuna taşır (soft delete).
  Future<void> deleteNote(String id) async {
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
    // Bekleyen debounce kaydı varsa aynı nesne olduğundan zaten güncel.
    _pendingSaves.remove(id);
    _saveTimers.remove(id)?.cancel();
    // Çöpe taşınan bir not için zamanlanmış hatırlatma tetiklenmemeli.
    for (final r in target.reminders) {
      unawaited(ReminderService.instance.cancel(r.notificationId));
    }

    // Çöp kutusuna taşınan not artık ana listede görünmemeli.
    state = state.where((n) => n.id != id).toList();
    // Çöp durumu (isDeleted) not dosyasının içinde olduğundan normal bir not
    // güncellemesi olarak Drive'a gider.
    await _persist(target);
  }

  /// Çöp kutusundaki bir notu geri yükler.
  Future<void> restoreNote(String id) async {
    final repository = ref.read(noteRepositoryProvider);
    final target = await repository.getNote(id);
    if (target == null) return;

    target.isDeleted = false;
    target.deletedAt = null;
    state = [...state.where((n) => n.id != id), target];
    await _persist(target);
  }

  /// Notu çöp kutusundan kalıcı olarak siler (yerelden ve Google Drive'dan).
  Future<void> permanentlyDeleteNote(String id) {
    return permanentlyDeleteMany([id]);
  }

  /// Çöp kutusundaki tüm notları kalıcı olarak siler (yerelden ve Google Drive'dan).
  Future<void> emptyTrash({
    void Function(int done, int total)? onProgress,
  }) async {
    final trashedValue = ref.exists(trashedNotesProvider)
        ? ref.read(trashedNotesProvider).value
        : null;
    final List<InknoteModel> trashed;
    if (trashedValue != null) {
      trashed = trashedValue;
    } else {
      final all = await ref.read(noteRepositoryProvider).getAllNotes();
      trashed = all.where((n) => n.isDeleted).toList();
    }
    await permanentlyDeleteMany(
      trashed.map((n) => n.id).toList(),
      onProgress: onProgress,
    );
  }

  /// Birden fazla notu kalıcı siler.
  ///
  /// Yerel silme (dosyalar + liste) hemen ve paralel yapılır, sonra Drive
  /// silmeleri sınırlı paralellikle yürür. [onProgress] yalnızca Drive
  /// aşamasını raporlar (done / total).
  Future<void> permanentlyDeleteMany(
    List<String> ids, {
    void Function(int done, int total)? onProgress,
  }) async {
    if (ids.isEmpty) return;
    final repository = ref.read(noteRepositoryProvider);
    final driveSync = ref.read(driveSyncServiceProvider);
    final idSet = ids.toSet();

    // 1. Notları bellekten topla. Bellekte olmayanlar (ör. çöp kutusu listesi
    //    yüklü değilken) yalnızca kendi dosyalarından okunur; tüm notlar
    //    gereksiz yere çözülmez.
    final trashedValue = ref.exists(trashedNotesProvider)
        ? ref.read(trashedNotesProvider).value
        : null;
    var universe = <InknoteModel>[...state, ...?trashedValue];
    final byId = <String, InknoteModel>{};
    for (final n in universe) {
      byId.putIfAbsent(n.id, () => n);
    }

    var needFullScan = false;
    for (final id in ids) {
      if (byId.containsKey(id)) continue;
      final n = await repository.getNote(id);
      if (n == null) continue;
      byId[id] = n;
      if (InknoteManager.assetNamesOfNote(n).isNotEmpty) needFullScan = true;
    }
    // Resim/PDF'i olan bir not diskten okunduysa, dosyaların başka notlarca
    // kullanılıp kullanılmadığını doğru anlamak için tüm notlara bakılır.
    if (needFullScan && trashedValue == null) {
      universe = await repository.getAllNotes();
    }

    // 2. Silinmeyen notların kullandığı dosyalar korunur (aynı resim başka
    //    notta da kullanılıyor olabilir).
    final keepAssets = <String>{};
    for (final n in universe) {
      if (!idSet.contains(n.id)) {
        keepAssets.addAll(InknoteManager.assetNamesOfNote(n));
      }
    }

    final deletions = <NoteDeletion>[];
    final assetsToDeleteLocally = <String>{};
    for (final id in ids) {
      final note = byId[id];
      final assets = note == null
          ? <String>{}
          : (InknoteManager.assetNamesOfNote(note)..removeAll(keepAssets));
      assetsToDeleteLocally.addAll(assets);
      deletions.add(NoteDeletion(id, assets.toList()));
      // Kalıcı silinen notun zamanlanmış hatırlatmaları da iptal edilmeli.
      if (note != null) {
        for (final r in note.reminders) {
          unawaited(ReminderService.instance.cancel(r.notificationId));
        }
      }

      // Bekleyen debounce kaydı silinen notu diriltmesin.
      _pendingSaves.remove(id);
      _saveTimers.remove(id)?.cancel();
    }

    // 3. Silinen notların PDF'leri gerçekten yerelden kaldırılıyorsa (başka
    //    canlı not aynı dosyayı kullanmıyorsa), Drive'daki OCR önbelleği de
    //    öksüz kalmasın diye içerik hash'i dosya silinmeden önce hesaplanır.
    final pdfHashesToDeleteFromDrive = <String>[];
    for (final id in ids) {
      final pdfPath = byId[id]?.pdfPath;
      if (pdfPath == null) continue;
      final assetName = InknoteManager.assetNameOfPath(pdfPath);
      if (assetName == null || !assetsToDeleteLocally.contains(assetName)) {
        continue;
      }
      try {
        pdfHashesToDeleteFromDrive.add(await PdfHashService.sha256File(pdfPath));
      } catch (_) {
        // Dosya zaten yoksa/okunamıyorsa Drive temizliği atlanır.
      }
    }

    // 4. Yerel silme: dosyalar paralel, UI hemen güncellenir.
    final assetsDir = await InknoteManager.assetsDirPath();
    await Future.wait([
      for (final id in ids) repository.deleteNote(id),
      for (final name in assetsToDeleteLocally)
        _deleteFileQuietly(p.join(assetsDir, name)),
    ]);
    state = state.where((n) => !idSet.contains(n.id)).toList();
    ref.invalidate(trashedNotesProvider);

    // 5. Google Drive'dan sil (ilerleme bildirilir).
    await driveSync.deleteNotes(deletions, onProgress: onProgress);

    // 6. Drive'daki OCR önbelleğini temizle (best-effort).
    if (pdfHashesToDeleteFromDrive.isNotEmpty) {
      final ocrCache = ref.read(pdfOcrCacheRepositoryProvider);
      await Future.wait(
        pdfHashesToDeleteFromDrive.map(ocrCache.delete),
      );
    }
  }

  Future<void> _deleteFileQuietly(String path) async {
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  /// Senkronizasyonun uzaktan getirdiği / sildiği notları listeye yansıtır.
  /// Tüm notları yeniden okumak yerine yalnızca değişenler okunur.
  Future<void> applyRemoteChanges(
    Set<String> changedIds,
    Set<String> removedIds,
  ) async {
    // İlk / tam eşitlemede çok sayıda not gelebilir: tek seferde yeniden oku.
    if (changedIds.length > 20) {
      await _loadNotes();
      return;
    }

    final repository = ref.read(noteRepositoryProvider);
    final loaded = <String, InknoteModel?>{};
    for (final id in changedIds) {
      loaded[id] = await repository.getNote(id);
    }

    final next = state
        .where((n) => !removedIds.contains(n.id) && !loaded.containsKey(n.id))
        .toList();
    loaded.forEach((id, note) {
      // Çöp kutusuna taşınmış notlar ana listede gösterilmez.
      if (note != null && !note.isDeleted) next.add(note);
    });
    state = next;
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

/// Senkronizasyonu yönetir.
///
///  * Yerel değişiklik: kayıttan hemen sonra tek not Drive'a gönderilir.
///  * Uzak değişiklik: Drive Changes API her ~4 sn'de bir (kullanıcı aktifken)
///    sorgulanır. Bir sorgu tek istektir; kota sınırının çok altında kalır.
///    Boşta kalındıkça aralık 15 → 30 sn'ye uzar, hata / kota durumunda
///    üstel olarak (en fazla 60 sn) geri çekilir.
class SyncStateNotifier extends Notifier<SyncStateData>
    with WidgetsBindingObserver {
  static const Duration _activeInterval = Duration(seconds: 4);
  static const Duration _idleInterval = Duration(seconds: 15);
  static const Duration _deepIdleInterval = Duration(seconds: 30);
  static const Duration _unfocusedInterval = Duration(seconds: 20);
  static const Duration _maxBackoff = Duration(seconds: 60);

  Timer? _pollTimer;
  Timer? _requestTimer;
  Duration? _currentDelay;
  bool _isSyncing = false;
  bool _rerun = false;
  bool _rerunFull = false;
  bool _rerunSilent = true;
  DateTime _lastActivity = DateTime.now();
  DateTime _nextSilentSignIn = DateTime.fromMillisecondsSinceEpoch(0);
  AppLifecycleState _lifecycle = AppLifecycleState.resumed;
  int _consecutiveErrors = 0;

  @override
  SyncStateData build() {
    WidgetsBinding.instance.addObserver(this);
    ref.onDispose(() {
      WidgetsBinding.instance.removeObserver(this);
      _pollTimer?.cancel();
      _requestTimer?.cancel();
    });

    _schedulePoll();
    return SyncStateData(SyncState.idle);
  }

  // ---- Zamanlama ----------------------------------------------------

  Duration? _computeInterval() {
    Duration base;
    if (_lifecycle == AppLifecycleState.resumed) {
      final idle = DateTime.now().difference(_lastActivity);
      if (idle < const Duration(minutes: 2)) {
        base = _activeInterval;
      } else if (idle < const Duration(minutes: 10)) {
        base = _idleInterval;
      } else {
        base = _deepIdleInterval;
      }
    } else if (Platform.isWindows && _lifecycle != AppLifecycleState.detached) {
      // Windows'ta pencere odağı kaybedince de (başka pencerede çalışırken)
      // arka planda daha seyrek eşitlemeye devam edilir.
      base = _unfocusedInterval;
    } else {
      return null; // Mobilde arka planda durdur.
    }

    if (_consecutiveErrors > 0) {
      final exp = _consecutiveErrors > 4 ? 4 : _consecutiveErrors;
      final backed = Duration(seconds: base.inSeconds * (1 << exp));
      return backed > _maxBackoff ? _maxBackoff : backed;
    }
    return base;
  }

  void _schedulePoll() {
    _pollTimer?.cancel();
    final delay = _computeInterval();
    _currentDelay = delay;
    if (delay == null) {
      _pollTimer = null;
      return;
    }
    _pollTimer = Timer(delay, () async {
      if (!_isSyncing) {
        await sync(silent: true);
      }
      _schedulePoll();
    });
  }

  /// Kullanıcı bir notu düzenlediğinde çağrılır: seyrek polling'e düşmüşse
  /// tekrar sık aralığa döner.
  void noteActivity() {
    _lastActivity = DateTime.now();
    final delay = _currentDelay;
    if (delay != null && delay > _activeInterval) {
      _schedulePoll();
    }
  }

  /// Bir not kaydedildikten sonra çağrılır: kısa bir birleştirme süresinden
  /// sonra hemen senkronizasyon yapılır.
  void requestSync() {
    noteActivity();
    _requestTimer?.cancel();
    _requestTimer = Timer(const Duration(milliseconds: 250), () {
      sync(silent: true);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState appState) {
    super.didChangeAppLifecycleState(appState);
    _lifecycle = appState;
    if (appState == AppLifecycleState.resumed) {
      _lastActivity = DateTime.now();
      _consecutiveErrors = 0;
      _schedulePoll();
      sync(silent: true);
    } else if (appState == AppLifecycleState.paused ||
        appState == AppLifecycleState.inactive ||
        appState == AppLifecycleState.hidden) {
      // Bekleyen kayıtları hemen yaz ve son bir gönderim yap; sonra (mobilde)
      // polling durur.
      final notes = ref.read(notesProvider.notifier);
      notes.flushPending().then((_) => sync(silent: true));
      _schedulePoll();
    }
  }

  // ---- Senkronizasyon -----------------------------------------------

  void _setState(SyncState s, [String? message]) {
    if (state.state == s && state.message == message) return;
    state = SyncStateData(s, message);
  }

  /// [silent] false ise (kullanıcı butona bastı) durum ve hata mesajları
  /// gösterilir. [full] true ise tüm klasör listelenip yerelle karşılaştırılır.
  Future<void> sync({bool silent = false, bool full = false}) async {
    if (_isSyncing) {
      // Çalışan tur bittikten sonra bir tur daha yapılır (istek kaybolmaz).
      _rerun = true;
      if (full) _rerunFull = true;
      _rerunSilent = _rerunSilent && silent;
      return;
    }
    _isSyncing = true;
    try {
      var runFull = full;
      var runSilent = silent;
      while (true) {
        _rerun = false;
        await _syncOnce(silent: runSilent, full: runFull);
        if (!_rerun) break;
        runFull = _rerunFull;
        runSilent = _rerunSilent;
        _rerunFull = false;
        _rerunSilent = true;
      }
    } finally {
      _isSyncing = false;
    }
  }

  void _showError(bool silent, String message) {
    if (silent) {
      _setState(SyncState.idle);
      return;
    }
    _setState(SyncState.error, message);
    Future.delayed(const Duration(seconds: 5), () {
      if (state.state == SyncState.error) {
        _setState(SyncState.idle);
      }
    });
  }

  Future<void> _syncOnce({required bool silent, required bool full}) async {
    final driveSync = ref.read(driveSyncServiceProvider);

    if (!driveSync.isSignedIn) {
      final now = DateTime.now();
      // Sessiz giriş denemeleri en fazla dakikada bir.
      if (silent && now.isBefore(_nextSilentSignIn)) return;
      try {
        if (!silent) _setState(SyncState.syncing, 'Giriş yapılıyor...');
        await driveSync.signIn(silent: silent);
      } catch (e) {
        _nextSilentSignIn = now.add(const Duration(seconds: 60));
        final errStr = e.toString().toLowerCase();
        if (errStr.contains('client is already closed') ||
            errStr.contains('invalid_grant')) {
          await driveSync.signOut();
          _showError(
            silent,
            'Oturum süresi dolmuş. Lütfen tekrar Cloud Sync tuşuna basarak giriş yapın.',
          );
          return;
        }
        _showError(silent, 'Giriş başarısız: $e');
        return;
      }
      if (!driveSync.isSignedIn) {
        _nextSilentSignIn = now.add(const Duration(seconds: 60));
        _setState(SyncState.idle); // Silent login aborted
        return;
      }
    }

    try {
      if (!silent) _setState(SyncState.syncing, 'Senkronize ediliyor...');

      final result = await driveSync.sync(full: full);
      _consecutiveErrors = 0;

      if (result.hasRemoteChanges) {
        _lastActivity = DateTime.now();
        await ref
            .read(notesProvider.notifier)
            .applyRemoteChanges(result.changed, result.removed);
        ref.invalidate(trashedNotesProvider);
      }

      if (!silent) {
        _setState(SyncState.success, 'Senkronizasyon başarılı');
        Future.delayed(const Duration(seconds: 3), () {
          if (state.state == SyncState.success) {
            _setState(SyncState.idle);
          }
        });
      } else {
        _setState(SyncState.idle);
      }
    } catch (e) {
      _consecutiveErrors++;
      debugPrint('Senkronizasyon hatası: $e');
      final errStr = e.toString().toLowerCase();
      if (errStr.contains('client is already closed') ||
          errStr.contains('invalid_grant')) {
        await driveSync.signOut();
        _showError(
          silent,
          'Oturum süresi dolmuş. Lütfen tekrar Cloud Sync tuşuna basarak giriş yapın.',
        );
        return;
      }
      _showError(silent, 'Hata: $e');
    }
  }
}
