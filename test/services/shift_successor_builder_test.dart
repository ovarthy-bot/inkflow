import 'package:flutter_test/flutter_test.dart';
import 'package:inkflow/services/suggestion/shift_successor_builder.dart';

void main() {
  group('extractContent', () {
    test('keeps only the ## Content section', () {
      const raw = '''
# Email Message

**From:** someone
**To:** someone else
**Subject:** KABİNİÇİ BAY 3 VARDİYA RAPORU

## Content

TC-LRF

TAKILDI VE BOSTİKLERİ SEALANT NRC KART

İyi Çalışmalar

Serkan KARACAK
Tel. +90 212 463 63 63
''';
      final content = ShiftSuccessorBuilder.extractContent(raw);
      expect(content, contains('TAKILDI VE BOSTİKLERİ'));
      expect(content, isNot(contains('From:')));
      expect(content, isNot(contains('Subject:')));
      expect(content, isNot(contains('Serkan KARACAK')));
      expect(content, isNot(contains('Tel.')));
    });

    test('returns empty string when there is no ## Content marker', () {
      expect(ShiftSuccessorBuilder.extractContent('no marker here'), '');
    });
  });

  group('buildSuccessors', () {
    test('counts the word immediately following each token', () {
      final successors = ShiftSuccessorBuilder.buildSuccessors([
        'TAKILDI VE BOSTİKLERİ. TAKILDI VE SEALANT. TAKILDI VE SEALANT.',
      ]);
      final next = successors['TAKILDI']!;
      expect(next.map((e) => e.key), ['VE']);
      expect(next.first.value, 3);
      final afterVe = successors['VE']!;
      expect(afterVe.first.key, 'SEALANT');
      expect(afterVe.first.value, 2);
    });

    test('sums counts across multiple documents instead of weighting '
        'per file', () {
      final successors = ShiftSuccessorBuilder.buildSuccessors([
        'SÖKÜLDÜ KABİNE',
        'SÖKÜLDÜ KABİNE',
        'SÖKÜLDÜ MONTAJI',
      ]);
      final next = successors['SÖKÜLDÜ']!;
      expect(next.first.key, 'KABİNE');
      expect(next.first.value, 2);
      expect(next.last.key, 'MONTAJI');
      expect(next.last.value, 1);
    });

    test('does not create a bigram across a document boundary', () {
      final successors = ShiftSuccessorBuilder.buildSuccessors([
        'BAŞLANDI DEVAM',
        'EDİLECEK TAKİBİ',
      ]);
      expect(successors['DEVAM'], isNull);
    });

    test('folds case so lowercase input still groups with the uppercase '
        'key', () {
      final successors = ShiftSuccessorBuilder.buildSuccessors([
        'takıldı ve TAKILDI VE',
      ]);
      final next = successors['TAKILDI']!;
      expect(next.first.key, 'VE');
      expect(next.first.value, 2);
    });

    test('keeps code-like tokens intact', () {
      final successors = ShiftSuccessorBuilder.buildSuccessors([
        'LH/RH SIDE EO-A320-2560-088 GEREĞİ W/O:3881052 NRC00001 '
            'FR47-FR70 ARASI',
      ]);
      expect(successors.containsKey('LH/RH'), isTrue);
      expect(successors.containsKey('EO-A320-2560-088'), isTrue);
      expect(successors.containsKey('W/O:3881052'), isTrue);
      expect(successors.containsKey('FR47-FR70'), isTrue);
    });

    test('does not use single-character tokens as keys', () {
      final successors = ShiftSuccessorBuilder.buildSuccessors([
        'A B TAKILDI VE',
      ]);
      expect(successors.containsKey('A'), isFalse);
      expect(successors.containsKey('B'), isFalse);
    });

    test('sorts by count descending, then Turkish alphabetical order', () {
      final successors = ShiftSuccessorBuilder.buildSuccessors([
        'TAKILDI ÇEKİLDİ. TAKILDI ASILDI. TAKILDI BAĞLANDI.',
      ]);
      final next = successors['TAKILDI']!.map((e) => e.key).toList();
      expect(next, ['ASILDI', 'BAĞLANDI', 'ÇEKİLDİ']);
    });

    test('also counts the word following each 2-word context '
        '(trigram)', () {
      final successors = ShiftSuccessorBuilder.buildSuccessors([
        'PANEL TAKILDI VE SÖKÜLDÜ. PANEL TAKILDI VE DEĞİŞTİRİLDİ. '
            'PANEL TAKILDI VE DEĞİŞTİRİLDİ.',
      ]);
      // Tek kelimeli anahtar hâlâ mevcut (geriye dönük uyumluluk).
      expect(successors['TAKILDI']!.first.key, 'VE');
      // İki kelimelik bağlam anahtarı ("PANEL TAKILDI") ayrıca üretilir ve
      // yalnızca o bağlamdaki ardılı sayar.
      final context = successors['PANEL TAKILDI']!;
      expect(context.first.key, 'VE');
      // "TAKILDI VE" bağlamından sonra en sık gelen kelime de doğru sayılır.
      final afterTakildiVe = successors['TAKILDI VE']!;
      expect(afterTakildiVe.first.key, 'DEĞİŞTİRİLDİ');
      expect(afterTakildiVe.first.value, 2);
    });

    test('2-word context does not span a document boundary', () {
      final successors = ShiftSuccessorBuilder.buildSuccessors([
        'PANEL TAKILDI',
        'VE SÖKÜLDÜ',
      ]);
      expect(successors['PANEL TAKILDI'], isNull);
    });

    test('skips a 2-word context whose first or second token is a '
        'single character', () {
      final successors = ShiftSuccessorBuilder.buildSuccessors([
        'A TAKILDI VE SÖKÜLDÜ',
      ]);
      expect(successors['A TAKILDI'], isNull);
    });
  });

  group('toJson', () {
    test('matches the {token: [{next, count}]} shape', () {
      final successors = ShiftSuccessorBuilder.buildSuccessors([
        'TAKILDI VE',
      ]);
      final json = ShiftSuccessorBuilder.toJson(successors);
      expect(json['TAKILDI'], [
        {'next': 'VE', 'count': 1},
      ]);
    });
  });
}
