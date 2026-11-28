import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../data/models/note_folder.dart';
import 'note_providers.dart';

final foldersProvider = NotifierProvider<FoldersNotifier, List<NoteFolder>>(() {
  return FoldersNotifier();
});

/// Klasör tanımlarını yönetir. Notlar yalnızca klasör kimliğini tutar; ad ve
/// renk bilgisi burada saklanır.
///
/// Kayıtlar silinenler dahil tutulur (tombstone), böylece bir klasörün
/// silinmesi sonradan geri dönmez.
class FoldersNotifier extends Notifier<List<NoteFolder>> {
  static const String _prefsKey = 'noteFolders';

  Map<String, NoteFolder> _records = {};

  @override
  List<NoteFolder> build() {
    final sync = ref.read(driveSyncServiceProvider);
    sync.attachFolderSync(readLocal: _registryJson, mergeRemote: _mergeRemote);
    ref.onDispose(sync.detachFolderSync);
    _load();
    return const [];
  }

  List<NoteFolder> _sorted() =>
      _records.values.toList()..sort((a, b) => a.id.compareTo(b.id));

  List<NoteFolder> _active() => [
    for (final folder in _sorted())
      if (!folder.deleted) folder,
  ];

  int _nowMs() => DateTime.now().millisecondsSinceEpoch;

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      final loaded = <String, NoteFolder>{};
      if (raw != null) {
        for (final e in jsonDecode(raw) as List<dynamic>) {
          final folder = NoteFolder.fromJson(e as Map<String, dynamic>);
          loaded[folder.id] = folder;
        }
      }
      // Yükleme bitmeden yapılan değişiklikler kaybolmasın diye birleştirilir.
      _records = mergeFolderRecords(loaded, _records.values);
      state = _active();
    } catch (e) {
      debugPrint('Klasörler yüklenemedi: $e');
    }
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _prefsKey,
      jsonEncode([for (final folder in _sorted()) folder.toJson()]),
    );
  }

  /// Senkronizasyon için tüm kayıtların (silinenler dahil) JSON gösterimi.
  Map<String, dynamic> _registryJson() => {
    'v': 1,
    'folders': [for (final folder in _sorted()) folder.toJson()],
  };

  /// Drive'dan gelen kayıtları yerelle birleştirir ve birleşimi döndürür.
  Future<Map<String, dynamic>> _mergeRemote(Map<String, dynamic> remote) async {
    final incoming = [
      for (final e in (remote['folders'] as List?) ?? const [])
        NoteFolder.fromJson(e as Map<String, dynamic>),
    ];
    _records = mergeFolderRecords(_records, incoming);
    final active = _active();
    if (!listEquals(active, state)) state = active;
    await _save();
    return _registryJson();
  }

  /// Yerel bir değişikliği kaydeder, Drive'a gönderilmek üzere işaretler ve
  /// hızlı bir senkronizasyon ister.
  Future<void> _commit() async {
    await _save();
    await ref.read(driveSyncServiceProvider).markFoldersDirty();
    ref.read(syncStateProvider.notifier).requestSync();
  }

  /// Verilen ad başka bir klasör tarafından kullanılıyor mu?
  bool isNameTaken(String name, {String? exceptFolderId}) {
    final lower = name.toLowerCase();
    return state.any(
      (f) => f.id != exceptFolderId && f.name.toLowerCase() == lower,
    );
  }

  NoteFolder? byId(String? folderId) {
    if (folderId == null) return null;
    for (final folder in state) {
      if (folder.id == folderId) return folder;
    }
    return null;
  }

  Future<NoteFolder> createFolder({
    required String name,
    required int colorValue,
  }) async {
    final now = _nowMs();
    final folder = NoteFolder(
      id: now.toString(),
      name: name,
      colorValue: colorValue,
      updatedAtMs: now,
    );
    _records[folder.id] = folder;
    state = _active();
    await _commit();
    return folder;
  }

  Future<void> updateFolder(NoteFolder folder) async {
    final stamped = folder.copyWith(updatedAtMs: _nowMs(), deleted: false);
    _records[stamped.id] = stamped;
    state = _active();
    await _commit();
  }

  /// Klasörü siler (tombstone) ve içindeki tüm notları klasörsüz bırakır.
  Future<void> deleteFolder(String folderId) async {
    final existing = _records[folderId];
    if (existing == null || existing.deleted) return;
    _records[folderId] = existing.copyWith(
      deleted: true,
      updatedAtMs: _nowMs(),
    );
    state = _active();
    await _commit();

    final notes = ref.read(notesProvider.notifier);
    for (final note in ref.read(notesProvider)) {
      if (note.folderId == folderId) {
        notes.moveToFolder(note, null);
      }
    }
  }
}
