import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../data/models/note_tag.dart';
import 'note_providers.dart';

final tagsProvider = NotifierProvider<TagsNotifier, List<NoteTag>>(() {
  return TagsNotifier();
});

/// Etiket tanımlarını yönetir. Notlar yalnızca etiket kimliklerini tutar;
/// ad ve renk bilgisi burada saklanır ve Drive'daki `tags.json` ile eşitlenir.
///
/// Kayıtlar silinenler dahil tutulur (tombstone), böylece bir cihazdaki silme
/// diğerinde etiketin geri dönmesine yol açmaz.
class TagsNotifier extends Notifier<List<NoteTag>> {
  static const String _prefsKey = 'noteTags';

  Map<String, NoteTag> _records = {};

  @override
  List<NoteTag> build() {
    final sync = ref.read(driveSyncServiceProvider);
    sync.attachTagSync(readLocal: _registryJson, mergeRemote: _mergeRemote);
    ref.onDispose(sync.detachTagSync);
    _load();
    return const [];
  }

  List<NoteTag> _sorted() =>
      _records.values.toList()..sort((a, b) => a.id.compareTo(b.id));

  List<NoteTag> _active() => [
    for (final tag in _sorted())
      if (!tag.deleted) tag,
  ];

  int _nowMs() => DateTime.now().millisecondsSinceEpoch;

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      final loaded = <String, NoteTag>{};
      if (raw != null) {
        for (final e in jsonDecode(raw) as List<dynamic>) {
          final tag = NoteTag.fromJson(e as Map<String, dynamic>);
          loaded[tag.id] = tag;
        }
      }
      // Yükleme bitmeden yapılan değişiklikler kaybolmasın diye birleştirilir.
      _records = mergeTagRecords(loaded, _records.values);
      state = _active();
    } catch (e) {
      debugPrint('Etiketler yüklenemedi: $e');
    }
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _prefsKey,
      jsonEncode([for (final tag in _sorted()) tag.toJson()]),
    );
  }

  /// Senkronizasyon için tüm kayıtların (silinenler dahil) JSON gösterimi.
  Map<String, dynamic> _registryJson() => {
    'v': 1,
    'tags': [for (final tag in _sorted()) tag.toJson()],
  };

  /// Drive'dan gelen kayıtları yerelle birleştirir ve birleşimi döndürür.
  Future<Map<String, dynamic>> _mergeRemote(Map<String, dynamic> remote) async {
    final incoming = [
      for (final e in (remote['tags'] as List?) ?? const [])
        NoteTag.fromJson(e as Map<String, dynamic>),
    ];
    _records = mergeTagRecords(_records, incoming);
    final active = _active();
    if (!listEquals(active, state)) state = active;
    await _save();
    return _registryJson();
  }

  /// Yerel bir değişikliği kaydeder, Drive'a gönderilmek üzere işaretler ve
  /// hızlı bir senkronizasyon ister.
  Future<void> _commit() async {
    await _save();
    await ref.read(driveSyncServiceProvider).markTagsDirty();
    ref.read(syncStateProvider.notifier).requestSync();
  }

  /// Verilen renk başka bir etiket tarafından kullanılıyor mu?
  bool isColorUsed(int colorValue, {String? exceptTagId}) {
    return state.any(
      (t) => t.colorValue == colorValue && t.id != exceptTagId,
    );
  }

  Future<NoteTag> createTag({required String name, required int colorValue}) async {
    final now = _nowMs();
    final tag = NoteTag(
      id: now.toString(),
      name: name,
      colorValue: colorValue,
      updatedAtMs: now,
    );
    _records[tag.id] = tag;
    state = _active();
    await _commit();
    return tag;
  }

  Future<void> updateTag(NoteTag tag) async {
    final stamped = tag.copyWith(updatedAtMs: _nowMs(), deleted: false);
    _records[stamped.id] = stamped;
    state = _active();
    await _commit();
  }

  /// Etiketi siler (tombstone olarak işaretler) ve bu etiketi kullanan tüm
  /// notlardan kaldırır.
  Future<void> deleteTag(String tagId) async {
    final existing = _records[tagId];
    if (existing == null || existing.deleted) return;
    _records[tagId] = existing.copyWith(deleted: true, updatedAtMs: _nowMs());
    state = _active();
    await _commit();

    final notes = ref.read(notesProvider.notifier);
    for (final note in ref.read(notesProvider)) {
      if (note.tags.contains(tagId)) {
        notes.updateTags(note, note.tags.where((id) => id != tagId).toList());
      }
    }
  }
}
