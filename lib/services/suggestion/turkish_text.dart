/// Türkçe metin yardımcıları: büyük/küçük harf dönüşümü, eşleştirme anahtarı
/// (aksansız karşılaştırma) ve imlecin altındaki kelimenin önekini bulma.
class TurkishText {
  TurkishText._();

  /// Türkçe alfabe sırası. Sıralama için kullanılır (ç, ğ, ı, ö, ş, ü ayrı
  /// harflerdir; Latin sıralamasında olduğu gibi c/g/i/o/s/u'nun yanına
  /// yerleşmezler).
  static const String _alphabet = 'abcçdefgğhıijklmnoöprsştuüvyz';

  static const Map<String, String> _foldMap = {
    'ç': 'c',
    'ğ': 'g',
    'ı': 'i',
    'ö': 'o',
    'ş': 's',
    'ü': 'u',
    'â': 'a',
    'î': 'i',
    'û': 'u',
  };

  static final RegExp _letterRun = RegExp(r'[\p{L}\p{M}]+', unicode: true);
  static final RegExp _letter = RegExp(r'[\p{L}\p{M}]', unicode: true);

  /// Türkçeye uygun küçük harf dönüşümü. Dart'ın varsayılanı 'I' harfini 'i'
  /// yapar; Türkçede 'I' → 'ı' ve 'İ' → 'i' olmalıdır.
  static String toLower(String input) =>
      input.replaceAll('I', 'ı').replaceAll('İ', 'i').toLowerCase();

  /// Türkçeye uygun büyük harf dönüşümü. Dart'ın varsayılanı 'i' harfini 'I'
  /// yapar; Türkçede 'i' → 'İ' ve 'ı' → 'I' olmalıdır.
  static String toUpper(String input) =>
      input.replaceAll('i', 'İ').replaceAll('ı', 'I').toUpperCase();

  /// Eşleştirme anahtarı: küçük harf + Türkçe aksanların sadeleştirilmesi.
  /// "öğretmen" ve "ogretmen" aynı anahtarı üretir, böylece aksansız yazılan
  /// kelime de önerilir.
  static String foldKey(String input) {
    final lower = toLower(input);
    final buffer = StringBuffer();
    for (final ch in lower.split('')) {
      buffer.write(_foldMap[ch] ?? ch);
    }
    return buffer.toString();
  }

  /// Metindeki harf/kelime karakteri mi?
  static bool isWordChar(String ch) => _letter.hasMatch(ch);

  /// Metindeki kelimeleri küçük harfe çevrilmiş olarak döndürür.
  static Iterable<String> words(String text) =>
      _letterRun.allMatches(text).map((m) => toLower(m.group(0)!));

  /// Türkçe alfabe sırasına göre karşılaştırma (büyük/küçük harf duyarsız).
  static int compareTr(String a, String b) {
    final la = toLower(a);
    final lb = toLower(b);
    final n = la.length < lb.length ? la.length : lb.length;
    for (var i = 0; i < n; i++) {
      final ra = _rank(la[i]);
      final rb = _rank(lb[i]);
      if (ra != rb) return ra.compareTo(rb);
    }
    return la.length.compareTo(lb.length);
  }

  static int _rank(String ch) {
    final index = _alphabet.indexOf(ch);
    // Alfabe dışı karakterler (rakam, sembol, yabancı harf) harflerden sonra
    // kendi kod noktalarına göre sıralanır.
    return index >= 0 ? index : 100 + ch.codeUnitAt(0);
  }

  /// İmlecin hemen solundaki kelimenin önekini döndürür. İmleç bir kelimenin
  /// sonunda değilse (sağında harf varsa) ya da solunda harf yoksa null döner;
  /// ortadaki kelimeler için öneri gösterilmez.
  static WordPrefix? currentWordPrefix(String text, int caret) {
    if (caret < 0 || caret > text.length) return null;
    if (caret < text.length && isWordChar(text[caret])) return null;
    var start = caret;
    while (start > 0 && isWordChar(text[start - 1])) {
      start--;
    }
    if (start == caret) return null;
    return WordPrefix(
      start: start,
      end: caret,
      text: text.substring(start, caret),
    );
  }
}

/// İmlecin solundaki kelime öneki. [start] ve [end], metindeki UTF-16 indeksleridir
/// ([end] imlecin konumudur).
class WordPrefix {
  const WordPrefix({required this.start, required this.end, required this.text});

  final int start;
  final int end;
  final String text;
}
