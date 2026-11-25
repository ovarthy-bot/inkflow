import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkflow/data/models/inknote_model.dart';
import 'package:inkflow/data/models/note_tag.dart';
import 'package:inkflow/providers/note_providers.dart';
import 'package:inkflow/providers/shift_successor_provider.dart';
import 'package:inkflow/providers/tag_provider.dart';

/// Diskten/Drive'dan bağımsız not listesi — bkz. shift_word_suggestion_test.dart.
class _FakeNotes extends NotesNotifier {
  _FakeNotes(this._initial);

  final List<InknoteModel> _initial;

  @override
  List<InknoteModel> build() => _initial;

  void setNotes(List<InknoteModel> notes) {
    state = notes;
  }
}

/// TagsNotifier'ın gerçek build()'i Drive senkronizasyonuna bağlandığından
/// (driveSyncServiceProvider), testte tamamen sabit bir liste döndürülür.
class _FakeTags extends TagsNotifier {
  _FakeTags(this._initial);

  final List<NoteTag> _initial;

  @override
  List<NoteTag> build() => _initial;

  void setTags(List<NoteTag> tags) {
    state = tags;
  }
}

void main() {
  InknoteModel noteWithText({
    required String id,
    required String text,
    List<String> tags = const [],
  }) {
    return InknoteModel(
      id: id,
      createdAt: DateTime(2026, 11, 8),
      updatedAt: DateTime(2026, 11, 8),
      tags: tags,
      texts: [
        TextData(
          id: '$id-t',
          text: text,
          x: 0,
          y: 0,
          colorValue: 0xFF000000,
          fontSize: 12.0,
        ),
      ],
    );
  }

  test(
    '"vardiya raporu" etiketli notlardan otomatik olarak sonraki-kelime '
    'sözlüğü üretilir; etiketsiz notlar katkıda bulunmaz',
    () {
      const tag = NoteTag(
        id: 'tag1',
        name: 'Vardiya Raporu',
        colorValue: 0xFFE53935,
      );
      final taggedNote = noteWithText(
        id: 'n1',
        text: 'TAKILDI VE BOSTİKLERİ SEALANT',
        tags: const ['tag1'],
      );
      final untaggedNote = noteWithText(id: 'n2', text: 'TAKILDI FARKLI');

      final container = ProviderContainer(
        overrides: [
          notesProvider.overrideWith(
            () => _FakeNotes([taggedNote, untaggedNote]),
          ),
          tagsProvider.overrideWith(() => _FakeTags(const [tag])),
        ],
      );
      addTearDown(container.dispose);

      final service = container.read(shiftSuccessorServiceProvider);

      expect(service.successorsOf('TAKILDI'), ['VE']);
    },
  );

  test(
    'etiket adı büyük/küçük harf ve Türkçe aksan farkı gözetmeden eşleşir',
    () {
      const tag = NoteTag(
        id: 'tag1',
        name: 'VARDİYA RAPORU',
        colorValue: 0xFFE53935,
      );
      final note = noteWithText(
        id: 'n1',
        text: 'KABİN KAPANDI',
        tags: const ['tag1'],
      );

      final container = ProviderContainer(
        overrides: [
          notesProvider.overrideWith(() => _FakeNotes([note])),
          tagsProvider.overrideWith(() => _FakeTags(const [tag])),
        ],
      );
      addTearDown(container.dispose);

      final service = container.read(shiftSuccessorServiceProvider);
      expect(service.successorsOf('KABİN'), ['KAPANDI']);
    },
  );

  test('"vardiya raporu" etiketi hiç yoksa dinamik sözlük boş kalır', () {
    final note = noteWithText(id: 'n1', text: 'TAKILDI VE');

    final container = ProviderContainer(
      overrides: [
        notesProvider.overrideWith(() => _FakeNotes([note])),
        tagsProvider.overrideWith(() => _FakeTags(const [])),
      ],
    );
    addTearDown(container.dispose);

    final service = container.read(shiftSuccessorServiceProvider);
    expect(service.successorsOf('TAKILDI'), isEmpty);
  });

  test(
    'yeni etiketli bir not eklenince sözlük yazma-duraklamasından sonra '
    'otomatik olarak güncellenir',
    () {
      fakeAsync((async) {
        const tag = NoteTag(
          id: 'tag1',
          name: 'Vardiya Raporu',
          colorValue: 0xFFE53935,
        );
        final fakeNotes = _FakeNotes([]);
        final fakeTags = _FakeTags(const [tag]);

        final container = ProviderContainer(
          overrides: [
            notesProvider.overrideWith(() => fakeNotes),
            tagsProvider.overrideWith(() => fakeTags),
          ],
        );
        addTearDown(container.dispose);

        final service = container.read(shiftSuccessorServiceProvider);
        expect(service.successorsOf('TAKILDI'), isEmpty);

        fakeNotes.setNotes([
          noteWithText(id: 'n1', text: 'TAKILDI VE', tags: const ['tag1']),
        ]);

        // Debounce dolmadan önce henüz yansımamış olmalı.
        async.elapse(const Duration(milliseconds: 500));
        expect(service.successorsOf('TAKILDI'), isEmpty);

        async.elapse(const Duration(milliseconds: 1500));
        expect(service.successorsOf('TAKILDI'), ['VE']);
      });
    },
  );
}
