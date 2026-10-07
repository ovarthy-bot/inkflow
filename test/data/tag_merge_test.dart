import 'package:flutter_test/flutter_test.dart';
import 'package:inkflow/data/models/note_tag.dart';

NoteTag _tag(
  String id, {
  String name = 'Etiket',
  int color = 0xFFE53935,
  int at = 1,
  bool deleted = false,
}) {
  return NoteTag(
    id: id,
    name: name,
    colorValue: color,
    updatedAtMs: at,
    deleted: deleted,
  );
}

Map<String, NoteTag> _map(Iterable<NoteTag> tags) => {
  for (final t in tags) t.id: t,
};

void main() {
  group('mergeTagRecords', () {
    test('uzaktaki daha yeni kayıt yereli değiştirir', () {
      final local = _map([_tag('1', name: 'Eski', at: 1)]);
      final merged = mergeTagRecords(local, [_tag('1', name: 'Yeni', at: 2)]);
      expect(merged['1']!.name, 'Yeni');
    });

    test('uzaktaki eski kayıt yereli ezmez', () {
      final local = _map([_tag('1', name: 'Yerel', at: 5)]);
      final merged = mergeTagRecords(local, [_tag('1', name: 'Uzak', at: 2)]);
      expect(merged['1']!.name, 'Yerel');
    });

    test('eşit zamanda yerel kayıt korunur', () {
      final local = _map([_tag('1', name: 'Yerel', at: 3)]);
      final merged = mergeTagRecords(local, [_tag('1', name: 'Uzak', at: 3)]);
      expect(merged['1']!.name, 'Yerel');
    });

    test('daha yeni silme (tombstone) etiketi siler, eski kayıt geri dirilmez', () {
      final local = _map([_tag('1', at: 1)]);
      final merged = mergeTagRecords(
        local,
        [_tag('1', at: 4, deleted: true)],
      );
      expect(merged['1']!.deleted, isTrue);

      // Silme daha eski bir kayıtla gelirse silinmiş etiket geri gelmez.
      final stillDeleted = mergeTagRecords(
        _map([_tag('1', at: 4, deleted: true)]),
        [_tag('1', at: 1)],
      );
      expect(stillDeleted['1']!.deleted, isTrue);
    });

    test('yalnızca yerelde olan kayıtlar korunur, uzaktakiler eklenir', () {
      final local = _map([_tag('1')]);
      final merged = mergeTagRecords(local, [_tag('2')]);
      expect(merged.keys, containsAll(['1', '2']));
    });

    test('birleşim iki yönde de aynı sonucu verir (yakınsama)', () {
      final a = _map([
        _tag('1', name: 'A-ad', at: 3),
        _tag('2', at: 7, deleted: true),
        _tag('3', at: 1),
      ]);
      final b = _map([
        _tag('1', name: 'B-ad', at: 5),
        _tag('2', at: 2),
        _tag('4', at: 6),
      ]);
      final ab = mergeTagRecords(a, b.values);
      final ba = mergeTagRecords(b, a.values);
      expect(ab, ba);
    });
  });

  group('NoteTag JSON', () {
    test('updatedAtMs ve deleted alanları korunur', () {
      final tag = _tag('9', at: 42, deleted: true);
      final restored = NoteTag.fromJson(tag.toJson());
      expect(restored, tag);
    });

    test('eski kayıtlarda (alan yok) varsayılanlar kullanılır', () {
      final legacy = NoteTag.fromJson({
        'id': '5',
        'name': 'Eski',
        'colorValue': 0xFF1E88E5,
      });
      expect(legacy.updatedAtMs, 0);
      expect(legacy.deleted, isFalse);
    });
  });
}
