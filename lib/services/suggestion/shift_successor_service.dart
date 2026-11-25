import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

import 'shift_successor_builder.dart';
import 'turkish_text.dart';

/// "Sonraki kelime" önerisi: bir token'dan hemen sonra en sık geçen kelimeleri
/// bulur. İki kaynaktan beslenir ve bunları birleştirir (bkz. [_rebuild]):
///   1. Statik: build-time üretilen `shift_successors.json` (bkz.
///      [loadDictionary] / scripts/build_shift_successors.dart).
///   2. Dinamik: kullanıcının "vardiya raporu" etiketli notlarından çıkarılan
///      metin (bkz. [loadFromNoteDocuments] / shift_successor_provider.dart)
///      — not eklendikçe/düzenlendikçe otomatik olarak güncellenir, elle
///      script çalıştırmaya gerek yoktur.
/// Bkz. [ShiftSuccessorBuilder] (iki kaynak için de aynı tokenize/sayma
/// mantığını sağlar) ve README.md ("Sonraki Kelime Önerisi" bölümü).
class ShiftSuccessorService {
  ShiftSuccessorService();

  static const String dictionaryAsset =
      'assets/dictionary/shift_successors.json';
  static const int maxSuggestions = 5;
  static const int minPrefixLength = 2;

  static final RegExp _cleanWordPattern = RegExp(
    r'^[A-ZÇĞİÖŞÜ0-9]+(?:/[A-ZÇĞİÖŞÜ0-9]+)*$',
  );
  static final RegExp _slashTermSubPattern = RegExp(
    r'[A-ZÇĞİÖŞÜ0-9]+(?:/[A-ZÇĞİÖŞÜ0-9]+)+',
  );

  final Map<String, Map<String, int>> _staticCounts = {};
  final Map<String, Map<String, int>> _dynamicCounts = {};

  Map<String, List<SuccessorEntry>> _successors = const {};
  Map<String, int> _tokenFreq = const {};
  List<MapEntry<String, int>> _vocabEntries = const [];

  bool get isLoaded => _successors.isNotEmpty;

  /// Bundled `shift_successors.json` dosyasını yükler (bir kez çağrılmalı).
  Future<void> loadDictionary() async {
    final jsonStr = await rootBundle.loadString(dictionaryAsset);
    loadFromJson(jsonStr);
  }

  /// Testler ve [loadDictionary] tarafından kullanılan ayrıştırma adımı.
  void loadFromJson(String jsonStr) {
    final decoded = jsonDecode(jsonStr) as Map<String, dynamic>;
    _staticCounts.clear();
    decoded.forEach((key, value) {
      final bucket = _staticCounts.putIfAbsent(key, () => <String, int>{});
      for (final entry in value as List) {
        final next = entry['next'] as String;
        final count = (entry['count'] as num).toInt();
        bucket.update(next, (v) => v + count, ifAbsent: () => count);
      }
    });
    _rebuild();
  }

  /// [documents] (her biri kullanıcının "vardiya raporu" etiketli bir
  /// notundan çıkarılan ham metin) için dinamik sözlüğü YENİDEN hesaplar.
  /// Artımlı DEĞİLDİR — çağıran taraf (bkz. shift_successor_provider.dart)
  /// her not değişikliğinde güncel notların TÜMÜNÜ vermelidir; önceki
  /// dinamik veri tamamen bu çağrının sonucuyla değiştirilir. Statik sözlük
  /// ([loadFromJson]) bundan etkilenmez, ikisi [_rebuild]'de birleştirilir.
  void loadFromNoteDocuments(Iterable<String> documents) {
    _dynamicCounts.clear();
    final built = ShiftSuccessorBuilder.buildSuccessors(documents);
    built.forEach((key, entries) {
      final bucket = _dynamicCounts.putIfAbsent(key, () => <String, int>{});
      for (final entry in entries) {
        bucket[entry.key] = entry.value;
      }
    });
    _rebuild();
  }

  /// Statik + dinamik sayıları birleştirip (aynı anahtar/ardıl çiftinde
  /// toplanarak) sıralı ardıl listelerini ve önek tamamlama sözlüğünü
  /// yeniden üretir.
  void _rebuild() {
    final merged = <String, Map<String, int>>{};
    void mergeFrom(Map<String, Map<String, int>> source) {
      source.forEach((key, bucket) {
        final target = merged.putIfAbsent(key, () => <String, int>{});
        bucket.forEach(
          (next, count) =>
              target.update(next, (v) => v + count, ifAbsent: () => count),
        );
      });
    }

    mergeFrom(_staticCounts);
    mergeFrom(_dynamicCounts);

    final outgoingCounts = <String, int>{};
    final incomingCounts = <String, int>{};
    final subSlashTerms = <String>{};
    final result = <String, List<SuccessorEntry>>{};

    void collectSubSlashTerms(String token) {
      if (token.contains('_')) return;
      for (final match in _slashTermSubPattern.allMatches(token)) {
        subSlashTerms.add(match.group(0)!);
      }
    }

    merged.forEach((key, bucket) {
      collectSubSlashTerms(key);
      var outSum = 0;
      final entries = bucket.entries
          .map((e) => SuccessorEntry(next: e.key, count: e.value))
          .toList()
        ..sort((a, b) {
          final byCount = b.count.compareTo(a.count);
          return byCount != 0 ? byCount : TurkishText.compareTr(a.next, b.next);
        });
      for (final entry in entries) {
        outSum += entry.count;
        incomingCounts.update(
          entry.next,
          (v) => v + entry.count,
          ifAbsent: () => entry.count,
        );
        collectSubSlashTerms(entry.next);
      }
      outgoingCounts[key] = outSum;
      result[key] = entries;
    });

    final tokenFreq = <String, int>{};
    final allTokens = <String>{...outgoingCounts.keys, ...incomingCounts.keys};
    for (final token in allTokens) {
      if (token.length < 2 || !_cleanWordPattern.hasMatch(token)) continue;
      final outCount = outgoingCounts[token] ?? 0;
      final inCount = incomingCounts[token] ?? 0;
      final freq = outCount > inCount ? outCount : inCount;
      if (freq > 0) {
        tokenFreq[token] = freq;
      }
    }
    for (final term in subSlashTerms) {
      tokenFreq.putIfAbsent(term, () => 1);
    }

    final vocabEntries = tokenFreq.entries.toList()
      ..sort((a, b) {
        final byCount = b.value.compareTo(a.value);
        return byCount != 0 ? byCount : TurkishText.compareTr(a.key, b.key);
      });

    _successors = result;
    _tokenFreq = tokenFreq;
    _vocabEntries = vocabEntries;
  }

  /// [token] ardıl önerisi olan tamamlanmış bir vardiya kelimesi mi?
  /// Çok düşük frekanslı (< 5) olup kendisiyle başlayan çok daha yaygın (> 2x)
  /// bir kelimenin öneki olan parçalar ("PAN" → "PANEL", "KAR" → "KART" gibi)
  /// henüz yazılmakta olan önek kabul edilir.
  bool isCompletedToken(String token) {
    final key = TurkishText.toUpper(token.trim());
    if (key.isEmpty) return false;
    final entries = _successors[key];
    if (entries == null || entries.isEmpty) return false;
    final ownFreq = _tokenFreq[key] ?? 0;
    if (ownFreq >= 5) return true;
    final folded = TurkishText.foldKey(key);
    for (final entry in _vocabEntries) {
      if (entry.value <= ownFreq * 2) break;
      final candidateFolded = TurkishText.foldKey(entry.key);
      if (candidateFolded != folded && candidateFolded.startsWith(folded)) {
        return false;
      }
    }
    return true;
  }

  /// [token] için en sık görülen ardıl kelimeleri (en fazla
  /// [maxSuggestions] adet) döndürür. Eşleşme TAM olmalı ve Türkçe büyük
  /// harfe çevrildikten sonra yapılır (`takıldı` == `TAKILDI`). Eşleşme
  /// yoksa boş liste döner.
  ///
  /// [priorToken] verilirse (yazılan [token]'dan HEMEN ÖNCEKİ tamamlanmış
  /// kelime), önce iki kelimelik bağlam anahtarı ("PRIORTOKEN TOKEN", bkz.
  /// [ShiftSuccessorBuilder.buildSuccessors]) denenir — bu daha spesifik
  /// eşleşme tek kelimeye bakan sonuçların ÖNÜNE eklenir. Bağlam eşleşmesi
  /// [maxSuggestions]'ı doldurmazsa kalan yerler tek-token sonuçlarıyla
  /// (aynı kelime iki kez sayılmadan) tamamlanır.
  List<String> successorsOf(String token, {String? priorToken}) {
    final key = TurkishText.toUpper(token.trim());
    if (key.isEmpty) return const [];
    final seen = <String>{};
    final results = <String>[];

    void collectFrom(List<SuccessorEntry>? entries) {
      if (entries == null) return;
      for (final entry in entries) {
        if (results.length >= maxSuggestions) return;
        if (seen.add(entry.next)) results.add(entry.next);
      }
    }

    if (priorToken != null && priorToken.trim().isNotEmpty) {
      final priorKey = TurkishText.toUpper(priorToken.trim());
      collectFrom(_successors['$priorKey $key']);
    }
    if (results.length < maxSuggestions) {
      collectFrom(_successors[key]);
    }
    return results;
  }

  /// Yazılmakta olan [prefix] için vardiya raporu verisinden yarım kelime
  /// tamamlama önerilerini (en fazla [maxSuggestions] adet) döndürür:
  ///   1. Varsa [priorToken] + [previousToken] iki kelimelik bağlamından
  ///      sonra en sık gelen ve [prefix] ile başlayan ardıl kelimeler (en
  ///      spesifik eşleşme, bkz. [ShiftSuccessorBuilder.buildSuccessors]),
  ///   2. Ardından (yer kalırsa) yalnızca [previousToken]'a bakan aynı tür
  ///      eşleşmeler (bağlama duyarlı tamamlama, tek kelime geriye bakar),
  ///   3. Ardından tüm vardiya sözlüğündeki en sık geçen kelimeler.
  /// Standart kelimeler için en az [minPrefixLength] karakter aranır; "/" gibi
  /// harf dışı sembol içeren ifadelerde ("B/C", "LH/RH", "W/O" vb.) bu sınır
  /// yok sayılır.
  List<String> suggestPrefix(
    String prefix, {
    String? previousToken,
    String? priorToken,
  }) {
    final folded = TurkishText.foldKey(prefix.trim());
    if (folded.isEmpty) return const [];
    final allowStandardWords = folded.length >= minPrefixLength;

    final seen = <String>{};
    final results = <String>[];

    bool accept(String candidate) {
      if (!allowStandardWords && !TurkishText.hasNonLetterSymbol(candidate)) {
        return false;
      }
      final key = TurkishText.foldKey(candidate);
      return key != folded && key.startsWith(folded) && seen.add(key);
    }

    void collectFrom(List<SuccessorEntry>? entries) {
      if (entries == null) return;
      for (final entry in entries) {
        if (results.length >= maxSuggestions) return;
        final next = entry.next;
        if (_cleanWordPattern.hasMatch(next) && accept(next)) {
          results.add(next);
        } else if (!next.contains('_')) {
          for (final match in _slashTermSubPattern.allMatches(next)) {
            if (results.length >= maxSuggestions) return;
            final sub = match.group(0)!;
            if (accept(sub)) results.add(sub);
          }
        }
      }
    }

    if (previousToken != null && previousToken.trim().isNotEmpty) {
      final prevKey = TurkishText.toUpper(previousToken.trim());
      if (priorToken != null && priorToken.trim().isNotEmpty) {
        final priorKey = TurkishText.toUpper(priorToken.trim());
        collectFrom(_successors['$priorKey $prevKey']);
      }
      if (results.length < maxSuggestions) {
        collectFrom(_successors[prevKey]);
      }
    }

    for (final entry in _vocabEntries) {
      if (results.length >= maxSuggestions) break;
      if (accept(entry.key)) results.add(entry.key);
    }
    return results;
  }

  /// Yazılmakta olan [prefix] için "/" gibi harf dışı sembol içeren vardiya
  /// ifadelerini ("B/C", "LH/RH", "W/O" vb.) döndürür. Önce [priorToken] +
  /// [previousToken] iki kelimelik bağlamındaki eşleşmeler, ardından (yer
  /// kalırsa) yalnızca [previousToken] ardıllarındaki eşleşmeler, en sonda
  /// genel "/" ifadeleri sıralanır (2 harf sınırı bu ifadeler için yok
  /// sayılır).
  List<String> matchingSymbolTerms(
    String prefix, {
    String? previousToken,
    String? priorToken,
  }) {
    final folded = TurkishText.foldKey(prefix.trim());
    if (folded.isEmpty) return const [];

    final seen = <String>{};
    final results = <String>[];

    bool accept(String candidate) {
      if (!TurkishText.hasNonLetterSymbol(candidate)) return false;
      final key = TurkishText.foldKey(candidate);
      return key != folded && key.startsWith(folded) && seen.add(key);
    }

    void collectFrom(List<SuccessorEntry>? entries) {
      if (entries == null) return;
      for (final entry in entries) {
        if (results.length >= maxSuggestions) return;
        if (accept(entry.next)) results.add(entry.next);
      }
    }

    if (previousToken != null && previousToken.trim().isNotEmpty) {
      final prevKey = TurkishText.toUpper(previousToken.trim());
      if (priorToken != null && priorToken.trim().isNotEmpty) {
        final priorKey = TurkishText.toUpper(priorToken.trim());
        collectFrom(_successors['$priorKey $prevKey']);
      }
      if (results.length < maxSuggestions) {
        collectFrom(_successors[prevKey]);
      }
    }

    for (final entry in _vocabEntries) {
      if (results.length >= maxSuggestions) break;
      if (accept(entry.key)) results.add(entry.key);
    }
    return results;
  }
}

class SuccessorEntry {
  const SuccessorEntry({required this.next, required this.count});

  final String next;
  final int count;
}
