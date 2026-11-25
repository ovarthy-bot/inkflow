import 'turkish_text.dart';

/// Vardiya raporu metinlerinden "bir sonraki kelime" sözlüğü üretir. Hem
/// `scripts/build_shift_successors.dart` (build-time) hem de testler
/// tarafından kullanılır — veri kaynağı değişse bile (yeni raporlar,
/// API'den çekilen metin) aynı mantık geçerli kalır.
class ShiftSuccessorBuilder {
  ShiftSuccessorBuilder._();

  /// Türkçe büyük harfler, rakamlar ve kod parçalarını birleştiren ayraçlar
  /// (/ - _ . :) korunur; böylece "LH/RH", "EO-A320-2560-088",
  /// "W/O:3881052" gibi token'lar tek parça kalır.
  static final RegExp tokenPattern = RegExp(
    r'[A-ZÇĞİÖŞÜ0-9]+(?:[/\-_.:][A-ZÇĞİÖŞÜ0-9]+)*',
  );

  static final RegExp _contentMarker = RegExp(
    r'##\s*Content',
    caseSensitive: false,
  );
  // Türkçe büyük/küçük harf eşlemesi (İ/i, I/ı) RegExp'in varsayılan
  // caseSensitive:false unicode katlamasıyla güvenilir çalışmadığından,
  // olası yazımlar (İyi/İYİ/Iyi/iyi) açıkça listelenir.
  static final RegExp _signOffMarker = RegExp(
    r'(İ[Yy][İi]|[Ii]yi)\s+[Çç]al[ıİ]şmalar',
  );

  /// Bir vardiya raporu e-postasının ham metninden yalnızca `## Content`
  /// bölümünü döndürür; e-posta başlıkları (From/To/Subject) bu işaretten
  /// ÖNCE kaldığı için otomatik olarak dışarıda kalır. "İyi Çalışmalar"
  /// satırından (imza/telefon/adres) itibaren olan kısım da kesilir.
  /// İşaret bulunamazsa boş string döner (dosya veri havuzuna katılmaz).
  static String extractContent(String fileText) {
    final contentMatch = _contentMarker.firstMatch(fileText);
    if (contentMatch == null) return '';
    var body = fileText.substring(contentMatch.end);
    final signOffMatch = _signOffMarker.firstMatch(body);
    if (signOffMatch != null) {
      body = body.substring(0, signOffMatch.start);
    }
    return body.trim();
  }

  /// İki kelimelik bağlam anahtarlarında ("TOKEN1 TOKEN2") iki token'ı
  /// ayıran karakter. Gerçek token'lar (bkz. [tokenPattern]) hiçbir zaman
  /// boşluk içermediğinden bu anahtarlar tek-token anahtarlarla asla
  /// çakışmaz — aynı döndürülen haritada (ve aynı JSON dosyasında) güvenle
  /// bir arada tutulabilirler.
  static const String contextSeparator = ' ';

  /// [documents] (her biri bir raporun [extractContent] çıktısı) için
  /// ardıl sözlüğünü üretir. İki seviye birlikte (aynı haritada) döner:
  ///   1. Tek token anahtar → hemen sonraki token (bigram frekansı).
  ///   2. İki ardışık token'dan oluşan bağlam anahtarı ("TOKEN1 TOKEN2") →
  ///      ondan sonraki token (trigram frekansı) — tahmin yalnızca son
  ///      yazılan kelimeye değil, ondan ÖNCEKİ kelimeye de baksın diye.
  ///      Çalışma zamanında ([ShiftSuccessorService]) bu daha spesifik
  ///      bağlam önce denenir, yetersizse tek-token anahtara düşülür.
  /// Aynı anahtar farklı dosyalarda geçtiğinde sayılar birlikte toplanır
  /// (dosya başına ayrı ağırlık yok); her dosya ayrı ayrı tokenize
  /// edildiğinden bir dosyanın son kelime(leri) başka bir dosyanın ilk
  /// kelimesine bağlanarak sahte bigram/trigram oluşturulmaz. Sonuç
  /// listeleri sayıya göre azalan, eşitlikte Türkçe alfabetik sırada döner.
  /// Tek karakterli token'lar anahtar (veya bağlam anahtarının bir parçası)
  /// olarak kabul edilmez (öneri değeri taşımazlar); ardıl değer olarak
  /// kabul edilir.
  static Map<String, List<MapEntry<String, int>>> buildSuccessors(
    Iterable<String> documents,
  ) {
    final counts = <String, Map<String, int>>{};
    for (final doc in documents) {
      final upper = TurkishText.toUpper(doc);
      final tokens = tokenPattern
          .allMatches(upper)
          .map((m) => m.group(0)!)
          .toList();
      for (var i = 0; i < tokens.length - 1; i++) {
        final key = tokens[i];
        if (key.length < 2) continue;
        final next = tokens[i + 1];
        final bucket = counts.putIfAbsent(key, () => <String, int>{});
        bucket.update(next, (v) => v + 1, ifAbsent: () => 1);
      }
      for (var i = 0; i < tokens.length - 2; i++) {
        final first = tokens[i];
        final second = tokens[i + 1];
        if (first.length < 2 || second.length < 2) continue;
        final key = '$first$contextSeparator$second';
        final next = tokens[i + 2];
        final bucket = counts.putIfAbsent(key, () => <String, int>{});
        bucket.update(next, (v) => v + 1, ifAbsent: () => 1);
      }
    }
    final result = <String, List<MapEntry<String, int>>>{};
    counts.forEach((key, bucket) {
      final entries = bucket.entries.toList()
        ..sort((a, b) {
          final byCount = b.value.compareTo(a.value);
          return byCount != 0 ? byCount : TurkishText.compareTr(a.key, b.key);
        });
      result[key] = entries;
    });
    return result;
  }

  /// [buildSuccessors] çıktısını `shift-successors.json` biçimine çevirir:
  /// `{ "TOKEN": [{ "next": "...", "count": N }, ...] }`.
  static Map<String, dynamic> toJson(
    Map<String, List<MapEntry<String, int>>> successors,
  ) {
    return {
      for (final entry in successors.entries)
        entry.key: [
          for (final e in entry.value) {'next': e.key, 'count': e.value},
        ],
    };
  }
}
