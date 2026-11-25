import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:inkflow/services/suggestion/suggestion_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('dictionary suggestions', () {
    test('matches by prefix, sorted alphabetically in Turkish order', () {
      final service = SuggestionService()
        ..addDictionaryWords(['araba', 'arabalar', 'araç', 'ayak', 'ev']);
      expect(service.suggest('ara'), ['araba', 'arabalar', 'araç']);
    });

    test('ignores prefixes shorter than the minimum length for plain words', () {
      final service = SuggestionService()..addDictionaryWords(['araba']);
      expect(service.suggest('a'), isEmpty);
    });

    test('bypasses minimum prefix length for slash expressions like B/C', () {
      final service = SuggestionService()
        ..addDictionaryWords(['bar', 'b/c', 'lh/rh']);
      expect(service.suggest('B'), ['b/c']);
      expect(service.suggest('B/'), ['b/c']);
      expect(service.suggest('B/C'), isEmpty);
    });

    test('learns slash expressions from user edits and shift_successors.json', () async {
      final service = SuggestionService();
      await service.recordEdit(before: '', after: 'B/C AREA TAKILDI.');
      expect(service.suggest('B'), ['b/c']);

      final shiftJson = File(SuggestionService.shiftSuccessorsAsset).readAsStringSync();
      final fromShift = SuggestionService()..addShiftSuccessorsJson(shiftJson);
      expect(fromShift.suggest('B'), contains('b/c'));
    });

    test('does not suggest the exact word that is already typed', () {
      final service = SuggestionService()
        ..addDictionaryWords(['araba', 'arabalar']);
      expect(service.suggest('araba'), ['arabalar']);
    });

    test('matches words typed without Turkish accents', () {
      final service = SuggestionService()..addDictionaryWords(['öğretmen']);
      expect(service.suggest('ogret'), ['öğretmen']);
      expect(service.suggest('öğret'), ['öğretmen']);
    });

    test('returns at most five suggestions', () {
      final service = SuggestionService()
        ..addDictionaryWords(List.generate(10, (i) => 'deneme$i'));
      expect(service.suggest('den'), hasLength(SuggestionService.maxSuggestions));
    });

    test('skips blank lines and comments in dictionary input', () {
      final service = SuggestionService()
        ..addDictionaryWords(['# yorum', '', '  ev  ', 'evet']);
      expect(service.suggest('ev'), ['evet']);
    });

    test('bundled dictionary asset loads and yields suggestions', () {
      // Testler proje kökünden çalıştığı için asset dosyası doğrudan okunur.
      final lines = File(SuggestionService.dictionaryAsset).readAsLinesSync();
      final service = SuggestionService()..addDictionaryWords(lines);
      expect(service.suggest('ev'), contains('evet'));
    });
  });

  group('user history ranking', () {
    test('frequently typed words come before dictionary words', () {
      final service = SuggestionService()
        ..addDictionaryWords(['araba', 'araç']);
      service.recordEdit(before: '', after: 'arabam arabam arabam');
      // Kullanıcının kelimesi sözlükteki alfabetik sıradan önce gelir.
      expect(service.suggest('ara'), ['arabam', 'araba', 'araç']);
    });

    test('user words are ordered by count, then alphabetically', () {
      final service = SuggestionService();
      service.recordEdit(before: '', after: 'bilgi bilim bilim');
      expect(service.suggest('bil'), ['bilim', 'bilgi']);
    });

    test('learns only newly added words, not words already counted', () async {
      final service = SuggestionService();
      await service.recordEdit(before: '', after: 'bilgi');
      // Aynı metin yeniden kaydedilince sayaç şişmemeli.
      await service.recordEdit(before: 'bilgi', after: 'bilgi');
      await service.recordEdit(before: 'bilgi', after: 'bilim bilim');
      await service.recordEdit(before: 'bilim bilim', after: 'bilim bilim');
      // bilgi: 1, bilim: 2 → bilim önce gelmeli.
      expect(service.suggest('bil'), ['bilim', 'bilgi']);
    });

    test('ignores single-letter fragments', () async {
      final service = SuggestionService();
      await service.recordEdit(before: '', after: 'a a a');
      expect(service.suggest('a'), isEmpty);
    });

    test('loads saved usage counts from shared preferences', () async {
      SharedPreferences.setMockInitialValues({
        SuggestionService.usagePrefsKey: jsonEncode({'evden': 5}),
      });
      final service = SuggestionService()..addDictionaryWords(['evet']);
      await service.loadUsage();
      expect(service.suggest('ev'), ['evden', 'evet']);
    });

    test('a corrupted usage record is ignored', () async {
      SharedPreferences.setMockInitialValues({
        SuggestionService.usagePrefsKey: 'bu json değil',
      });
      final service = SuggestionService()..addDictionaryWords(['evet']);
      await service.loadUsage();
      expect(service.suggest('ev'), ['evet']);
    });
  });
}
