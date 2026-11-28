import 'package:flutter_test/flutter_test.dart';
import 'package:inkflow/data/models/note_folder.dart';

void main() {
  group('NoteFolder JSON', () {
    test('toJson/fromJson round-trip', () {
      const folder = NoteFolder(
        id: '1',
        name: 'Ders',
        colorValue: 0xFF1E88E5,
        updatedAtMs: 1700000000000,
      );

      final restored = NoteFolder.fromJson(folder.toJson());

      expect(restored, folder);
    });

    test('eski kayıtlarda updatedAtMs ve deleted yoksa varsayılan alınır', () {
      final restored = NoteFolder.fromJson({
        'id': '2',
        'name': 'Arşiv',
        'colorValue': 0xFF7CB342,
      });

      expect(restored.updatedAtMs, 0);
      expect(restored.deleted, isFalse);
    });
  });

  group('mergeFolderRecords', () {
    test('daha yeni updatedAtMs kazanır', () {
      const local = NoteFolder(
        id: 'a',
        name: 'Yerel',
        colorValue: 1,
        updatedAtMs: 100,
      );
      const remote = NoteFolder(
        id: 'a',
        name: 'Uzak',
        colorValue: 1,
        updatedAtMs: 200,
      );

      final merged = mergeFolderRecords({'a': local}, [remote]);

      expect(merged['a']!.name, 'Uzak');
    });

    test('eşitlikte yerel kayıt korunur', () {
      const local = NoteFolder(
        id: 'a',
        name: 'Yerel',
        colorValue: 1,
        updatedAtMs: 100,
      );
      const remote = NoteFolder(
        id: 'a',
        name: 'Uzak',
        colorValue: 1,
        updatedAtMs: 100,
      );

      final merged = mergeFolderRecords({'a': local}, [remote]);

      expect(merged['a']!.name, 'Yerel');
    });

    test('tombstone uzak kaydı yereldeki aktif kaydı siler', () {
      const local = NoteFolder(
        id: 'a',
        name: 'Ders',
        colorValue: 1,
        updatedAtMs: 100,
      );
      const remoteTombstone = NoteFolder(
        id: 'a',
        name: 'Ders',
        colorValue: 1,
        updatedAtMs: 300,
        deleted: true,
      );

      final merged = mergeFolderRecords({'a': local}, [remoteTombstone]);

      expect(merged['a']!.deleted, isTrue);
    });

    test('bilinmeyen uzak kayıt birleşime eklenir', () {
      const remote = NoteFolder(
        id: 'b',
        name: 'Yeni',
        colorValue: 2,
        updatedAtMs: 50,
      );

      final merged = mergeFolderRecords(const {}, [remote]);

      expect(merged.keys, ['b']);
    });
  });
}
