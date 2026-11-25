import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:inkflow/services/suggestion/shift_successor_service.dart';

void main() {
  ShiftSuccessorService buildService(Map<String, dynamic> dictionary) {
    return ShiftSuccessorService()..loadFromJson(jsonEncode(dictionary));
  }

  test('returns the next words for an exact uppercase match', () {
    final service = buildService({
      'TAKILDI': [
        {'next': 'VE', 'count': 5},
        {'next': 'SEALANT', 'count': 2},
      ],
    });
    expect(service.successorsOf('TAKILDI'), ['VE', 'SEALANT']);
  });

  test('matches lowercase input against the uppercase dictionary key', () {
    final service = buildService({
      'TAKILDI': [
        {'next': 'VE', 'count': 5},
      ],
    });
    expect(service.successorsOf('takıldı'), ['VE']);
  });

  test('returns an empty list for an unknown token', () {
    final service = buildService({
      'TAKILDI': [
        {'next': 'VE', 'count': 5},
      ],
    });
    expect(service.successorsOf('XYZ123'), isEmpty);
  });

  test('caps results at maxSuggestions (5)', () {
    final service = buildService({
      'KABİN': [
        for (var i = 0; i < 8; i++) {'next': 'WORD$i', 'count': 8 - i},
      ],
    });
    expect(service.successorsOf('KABİN'), hasLength(5));
    expect(service.successorsOf('KABİN').first, 'WORD0');
  });

  test('preserves code-like keys such as LH/RH and W/O:3881052', () {
    final service = buildService({
      'LH/RH': [
        {'next': 'SIDE', 'count': 1},
      ],
      'W/O:3881052': [
        {'next': 'T/C:26963500', 'count': 1},
      ],
    });
    expect(service.successorsOf('LH/RH'), ['SIDE']);
    expect(service.successorsOf('W/O:3881052'), ['T/C:26963500']);
  });

  test('isLoaded reflects whether any data was parsed', () {
    final empty = ShiftSuccessorService();
    expect(empty.isLoaded, isFalse);
    final loaded = buildService({
      'A': [
        {'next': 'B', 'count': 1},
      ],
    });
    expect(loaded.isLoaded, isTrue);
  });

  test('suggestPrefix completes shift vocabulary and prioritizes previousToken successors', () {
    final service = buildService({
      'FLOOR': [
        {'next': 'PANELLER', 'count': 4},
        {'next': 'PANEL', 'count': 2},
      ],
      'EXIT': [
        {'next': 'PANEL', 'count': 10},
      ],
      'TAKILDI': [
        {'next': 'B/C', 'count': 3},
      ],
    });

    // Genel frekansa göre PANEL (12) > PANELLER (4)
    expect(service.suggestPrefix('PA'), ['PANEL', 'PANELLER']);
    // Ancak önceki kelime FLOOR ise onun ardılları (PANELLER: 4, PANEL: 2) önceliklidir.
    expect(
      service.suggestPrefix('PA', previousToken: 'FLOOR'),
      ['PANELLER', 'PANEL'],
    );
    // "/" içeren ifadelerde 2 harf sınırı yok sayılır.
    expect(service.suggestPrefix('B'), ['B/C']);
    expect(service.suggestPrefix('F'), isEmpty);
  });

  test('successorsOf prefers the 2-word context over the single previous '
      'word, falling back when there is no context match', () {
    final service = buildService({
      'TAKILDI': [
        {'next': 'VE', 'count': 10},
        {'next': 'SEALANT', 'count': 1},
      ],
      'PANEL TAKILDI': [
        {'next': 'SEALANT', 'count': 5},
      ],
    });

    // Bağlam yoksa tek kelimeye bakan sıralama geçerli.
    expect(service.successorsOf('TAKILDI'), ['VE', 'SEALANT']);
    // "PANEL TAKILDI" bağlamı varsa önce onun ardılı (SEALANT) gelir,
    // ardından yer kalırsa tek-kelime ardılları (VE) eklenir.
    expect(
      service.successorsOf('TAKILDI', priorToken: 'PANEL'),
      ['SEALANT', 'VE'],
    );
    // Bilinmeyen bir bağlam tek-kelime sonucuna düşer.
    expect(
      service.successorsOf('TAKILDI', priorToken: 'KART'),
      ['VE', 'SEALANT'],
    );
  });

  test('suggestPrefix prefers 2-word context completions over '
      'single-word-context ones', () {
    final service = buildService({
      'FLOOR': [
        {'next': 'PANELLER', 'count': 4},
        {'next': 'PANEL', 'count': 2},
      ],
      'EXIT FLOOR': [
        {'next': 'PANEL', 'count': 1},
      ],
    });

    expect(
      service.suggestPrefix(
        'PA',
        previousToken: 'FLOOR',
        priorToken: 'EXIT',
      ),
      ['PANEL', 'PANELLER'],
    );
    expect(
      service.suggestPrefix('PA', previousToken: 'FLOOR'),
      ['PANELLER', 'PANEL'],
    );
  });

  test('isCompletedToken distinguishes established shift words from rare prefix fragments', () {
    final service = buildService({
      'PAN': [
        {'next': 'TAKILDI', 'count': 1},
      ],
      'PANEL': [
        {'next': 'TAKILDI', 'count': 20},
      ],
      'PANELLER': [
        {'next': 'TAKILDI', 'count': 30},
      ],
    });

    // PAN (count: 1) çok daha yaygın PANEL (20) ve PANELLER (30) kelimelerinin
    // öneki olduğu için henüz tamamlanmamış önek sayılır.
    expect(service.isCompletedToken('PAN'), isFalse);
    // PANEL (count: 20 >= 5) ise kendi başına tamamlanmış bir vardiya kelimesidir.
    expect(service.isCompletedToken('PANEL'), isTrue);
  });
}
