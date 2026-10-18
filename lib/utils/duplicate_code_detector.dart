import 'package:flutter/widgets.dart' show TextRange;

/// VARDİYA RAPORU modunda, aynı bakım kodunun (NRC/A330/A320/EO referansı)
/// aynı not içinde birden fazla yerde geçip geçmediğini bulur — tekrar eden
/// kodlar kullanıcıya kırmızı renkle işaretlenerek gösterilir.
class DuplicateCodeDetector {
  DuplicateCodeDetector._();

  /// Takip edilen kod kalıpları. `EO-` alternatifi listede EN BAŞTA yer alır:
  /// "EO-A330-2520-011" gibi bir kod kendi içinde "A330-..." alt dizisini
  /// barındırabilir, ve `RegExp.allMatches` soldan sağa tarayıp her konumda
  /// alternatifleri sırayla dener — EO- önce denendiği ve tüm kodu
  /// tükettiği için, aynı kod yanlışlıkla ayrı bir A330 kodu olarak da
  /// eşleşmez.
  static final RegExp pattern = RegExp(
    r'\bEO-[A-Za-z0-9-]+\b'
    r'|\bA330-[0-9-]+\b'
    r'|\bA320-[0-9-]+\b'
    r'|\bNRC\d+\b',
    caseSensitive: false,
  );

  /// [texts] (notun her bir metin/checklist satırı içeriği) içinde TOPLAMDA
  /// birden fazla yerde geçen kodların kümesini döndürür (büyük/küçük harf
  /// duyarsız karşılaştırılır, büyük harfle saklanır).
  static Set<String> findDuplicates(Iterable<String> texts) {
    final counts = <String, int>{};
    for (final text in texts) {
      for (final m in pattern.allMatches(text)) {
        final key = m.group(0)!.toUpperCase();
        counts.update(key, (v) => v + 1, ifAbsent: () => 1);
      }
    }
    return {
      for (final entry in counts.entries)
        if (entry.value > 1) entry.key,
    };
  }

  /// [text] içinde, [duplicateValues] kümesindeki bir kodla eşleşen
  /// aralıkları (UTF-16 indeksi, sıralı ve çakışmasız) döndürür.
  static List<TextRange> matchRangesIn(
    String text,
    Set<String> duplicateValues,
  ) {
    if (duplicateValues.isEmpty) return const [];
    final ranges = <TextRange>[];
    for (final m in pattern.allMatches(text)) {
      if (duplicateValues.contains(m.group(0)!.toUpperCase())) {
        ranges.add(TextRange(start: m.start, end: m.end));
      }
    }
    return ranges;
  }
}
