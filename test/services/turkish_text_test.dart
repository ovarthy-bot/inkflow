import 'package:flutter_test/flutter_test.dart';
import 'package:inkflow/services/suggestion/turkish_text.dart';

void main() {
  group('toLower', () {
    test('maps dotless I to ı and dotted İ to i', () {
      expect(TurkishText.toLower('I'), 'ı');
      expect(TurkishText.toLower('İSTANBUL'), 'istanbul');
      expect(TurkishText.toLower('ÇİÇEK'), 'çiçek');
    });
  });

  group('foldKey', () {
    test('strips Turkish accents so typed-without-accents words match', () {
      expect(TurkishText.foldKey('öğretmen'), 'ogretmen');
      expect(TurkishText.foldKey('Işık'), 'isik');
      expect(TurkishText.foldKey('Şekil'), 'sekil');
      expect(TurkishText.foldKey('ÇÜRÜK'), 'curuk');
    });
  });

  group('compareTr', () {
    test('orders by Turkish alphabet, not Latin alphabet', () {
      // ç, ğ, ı, ö, ş, ü Latin karşılıklarından ayrı harflerdir.
      expect(TurkishText.compareTr('çay', 'cam'), greaterThan(0));
      expect(TurkishText.compareTr('ılık', 'ilk'), lessThan(0));
      expect(TurkishText.compareTr('öz', 'p'), lessThan(0));
    });

    test('sorts a mixed list in Turkish order', () {
      final words = ['zil', 'çay', 'cam', 'ılık', 'ilk', 'şeker', 'sepet'];
      words.sort(TurkishText.compareTr);
      expect(words, ['cam', 'çay', 'ılık', 'ilk', 'sepet', 'şeker', 'zil']);
    });
  });

  group('currentWordPrefix', () {
    test('returns the word fragment before the caret at the end of text', () {
      final prefix = TurkishText.currentWordPrefix('merhaba arab', 12);
      expect(prefix, isNotNull);
      expect(prefix!.text, 'arab');
      expect(prefix.start, 8);
      expect(prefix.end, 12);
    });

    test('works when the caret sits at a word end followed by a space', () {
      final prefix = TurkishText.currentWordPrefix('arab araba', 4);
      expect(prefix?.text, 'arab');
    });

    test('returns null when the caret is inside a word', () {
      expect(TurkishText.currentWordPrefix('araba', 3), isNull);
    });

    test('returns null when there is no letter before the caret', () {
      expect(TurkishText.currentWordPrefix('  ', 2), isNull);
      expect(TurkishText.currentWordPrefix('', 0), isNull);
    });

    test('handles Turkish letters and punctuation boundaries', () {
      expect(TurkishText.currentWordPrefix('öğr', 3)?.text, 'öğr');
      expect(TurkishText.currentWordPrefix('bu, öğr', 7)?.text, 'öğr');
    });

    test('rejects out-of-range caret offsets', () {
      expect(TurkishText.currentWordPrefix('ara', -1), isNull);
      expect(TurkishText.currentWordPrefix('ara', 4), isNull);
    });

    test('includes slash inside or after a word prefix, but ignores leading slash', () {
      expect(TurkishText.currentWordPrefix('B/', 2)?.text, 'B/');
      expect(TurkishText.currentWordPrefix('B/C', 3)?.text, 'B/C');
      expect(TurkishText.currentWordPrefix('B/C', 1), isNull);
      expect(TurkishText.currentWordPrefix('/', 1), isNull);
    });
  });

  group('words and symbol detection', () {
    test('keeps slash-joined expressions together when tokenizing', () {
      expect(TurkishText.words('B/C AREA LH/RH').toList(), [
        'b/c',
        'area',
        'lh/rh',
      ]);
      expect(TurkishText.hasNonLetterSymbol('b/c'), isTrue);
      expect(TurkishText.hasNonLetterSymbol('area'), isFalse);
    });
  });
}
