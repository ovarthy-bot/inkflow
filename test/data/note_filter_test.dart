import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkflow/data/models/inknote_model.dart';
import 'package:inkflow/data/models/note_filter.dart';
import 'package:inkflow/data/models/note_tag.dart';

InknoteModel _note({
  String id = '1',
  String title = 'Not',
  List<String> tags = const [],
  DateTime? updatedAt,
  bool isQuickMemo = false,
}) {
  final date = updatedAt ?? DateTime(2026, 10, 5, 12);
  return InknoteModel(
    id: id,
    title: title,
    tags: [...tags],
    createdAt: date,
    updatedAt: date,
    isQuickMemo: isQuickMemo,
  );
}

void main() {
  final now = DateTime(2026, 10, 5, 15);

  group('NoteFilter', () {
    test('varsayılan filtre her notu geçirir ve aktif değildir', () {
      const filter = NoteFilter();
      expect(filter.isActive, isFalse);
      expect(filter.matches(_note(), now), isTrue);
    });

    test(
      'etiket filtresi seçili etiketlerden en az birine sahip notları alır',
      () {
        final filter = NoteFilter(tagIds: {'a', 'b'});
        expect(filter.matches(_note(tags: ['a']), now), isTrue);
        expect(filter.matches(_note(tags: ['c', 'b']), now), isTrue);
        expect(filter.matches(_note(tags: ['c']), now), isFalse);
        expect(filter.matches(_note(), now), isFalse);
      },
    );

    test('bugün filtresi yalnızca aynı günü geçirir', () {
      const filter = NoteFilter(date: DateFilter.today);
      expect(
        filter.matches(_note(updatedAt: DateTime(2026, 10, 5, 0, 1)), now),
        isTrue,
      );
      expect(
        filter.matches(_note(updatedAt: DateTime(2026, 10, 4, 23, 59)), now),
        isFalse,
      );
    });

    test('son 7 gün ve son 30 gün sınırları', () {
      const week = NoteFilter(date: DateFilter.last7Days);
      const month = NoteFilter(date: DateFilter.last30Days);
      final sixDaysAgo = DateTime(2026, 9, 29, 15);
      final twentyDaysAgo = DateTime(2026, 9, 15, 15);
      final fortyDaysAgo = DateTime(2026, 8, 26, 15);

      expect(week.matches(_note(updatedAt: sixDaysAgo), now), isTrue);
      expect(week.matches(_note(updatedAt: twentyDaysAgo), now), isFalse);
      expect(month.matches(_note(updatedAt: twentyDaysAgo), now), isTrue);
      expect(month.matches(_note(updatedAt: fortyDaysAgo), now), isFalse);
    });

    test('özel tarih aralığı baştan ve sondan dahil (gün bazında) çalışır', () {
      final filter = NoteFilter(
        date: DateFilter.custom,
        customRange: DateTimeRange(
          start: DateTime(2026, 10, 1, 18),
          end: DateTime(2026, 10, 3, 9),
        ),
      );
      expect(
        filter.matches(_note(updatedAt: DateTime(2026, 10, 1, 0, 5)), now),
        isTrue,
      );
      expect(
        filter.matches(_note(updatedAt: DateTime(2026, 10, 3, 23, 50)), now),
        isTrue,
      );
      expect(
        filter.matches(_note(updatedAt: DateTime(2026, 10, 4, 0, 1)), now),
        isFalse,
      );
      expect(
        filter.matches(_note(updatedAt: DateTime(2026, 9, 30, 23, 59)), now),
        isFalse,
      );
    });

    test(
      'Quick Memo filtresi yalnız hızlı notları / hızlı notlar hariç tutar',
      () {
        const only = NoteFilter(quickMemo: QuickMemoFilter.onlyQuickMemo);
        const exclude = NoteFilter(quickMemo: QuickMemoFilter.excludeQuickMemo);
        final memo = _note(isQuickMemo: true);
        final regular = _note();

        expect(only.matches(memo, now), isTrue);
        expect(only.matches(regular, now), isFalse);
        expect(exclude.matches(memo, now), isFalse);
        expect(exclude.matches(regular, now), isTrue);
      },
    );

    test('silinmiş etiketler filtreden çıkarılır', () {
      final filter = NoteFilter(tagIds: {'a', 'silinmis'});
      final pruned = filter.retainingTags({'a', 'b'});
      expect(pruned.tagIds, {'a'});
      expect(pruned.matches(_note(tags: ['a']), now), isTrue);
      expect(pruned.matches(_note(tags: ['silinmis']), now), isFalse);
    });

    test('filtreler birlikte uygulanır (AND)', () {
      final filter = NoteFilter(
        tagIds: {'a'},
        quickMemo: QuickMemoFilter.onlyQuickMemo,
      );
      expect(
        filter.matches(_note(tags: ['a'], isQuickMemo: true), now),
        isTrue,
      );
      expect(filter.matches(_note(tags: ['a']), now), isFalse);
      expect(filter.matches(_note(isQuickMemo: true), now), isFalse);
    });
  });

  group('InknoteModel.isQuickMemo', () {
    Map<String, dynamic> json({
      String? title,
      bool? isQuickMemo,
      String? pdfPath,
    }) => {
      'id': '1',
      'title': title ?? 'Not',
      'createdAt': DateTime(2026, 10, 5).toIso8601String(),
      'updatedAt': DateTime(2026, 10, 5).toIso8601String(),
      'pdfPath': pdfPath,
      'isQuickMemo': ?isQuickMemo,
    };

    test('bayrak kaydedilip geri okunur', () {
      final note = InknoteModel.fromJson(json(isQuickMemo: true));
      expect(note.isQuickMemo, isTrue);
      expect(note.toJson()['isQuickMemo'], isTrue);
    });

    test('bayrağı olmayan eski hızlı notlar başlık ön ekinden tanınır', () {
      final legacy = InknoteModel.fromJson(
        json(title: 'Quick Memo - Oct 05, 12:00'),
      );
      expect(legacy.isQuickMemo, isTrue);
    });

    test('PDF içeren ya da normal notlar hızlı not sayılmaz', () {
      expect(
        InknoteModel.fromJson(json(title: 'Ders notu')).isQuickMemo,
        isFalse,
      );
      expect(
        InknoteModel.fromJson(
          json(title: 'Quick Memo - belge.pdf', pdfPath: '/x/belge.pdf'),
        ).isQuickMemo,
        isFalse,
      );
    });
  });

  group('NoteTag', () {
    test('JSON dönüşümü kimlik, ad ve rengi korur', () {
      const tag = NoteTag(id: '42', name: 'İş', colorValue: 0xFF1E88E5);
      final restored = NoteTag.fromJson(tag.toJson());
      expect(restored.id, '42');
      expect(restored.name, 'İş');
      expect(restored.colorValue, 0xFF1E88E5);
    });

    test(
      'palet renkleri birbirinden farklıdır (her etiket özel renk alır)',
      () {
        final values = noteTagPalette.map((c) => c.toARGB32()).toSet();
        expect(values.length, noteTagPalette.length);
      },
    );
  });
}
