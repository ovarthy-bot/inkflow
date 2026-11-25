import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;
import 'package:shared_preferences/shared_preferences.dart';

import 'turkish_text.dart';

/// Eşleştirme anahtarına (aksansız, küçük harf) göre indekslenmiş önek ağacı.
class WordTrie {
  final _TrieNode _root = _TrieNode();

  void insert(String word) {
    var node = _root;
    for (final ch in TurkishText.foldKey(word).split('')) {
      node = node.children.putIfAbsent(ch, _TrieNode.new);
    }
    if (!node.words.contains(word)) {
      node.words.add(word);
    }
  }

  /// [foldedPrefix] (eşleştirme anahtarı biçiminde) ile başlayan tüm kelimeleri
  /// orijinal haliyle döndürür.
  List<String> wordsWithPrefix(String foldedPrefix) {
    var node = _root;
    for (final ch in foldedPrefix.split('')) {
      final next = node.children[ch];
      // Çağıran sonucu sıralayabilsin diye değiştirilebilir bir liste döndürülür.
      if (next == null) return <String>[];
      node = next;
    }
    final result = <String>[];
    void collect(_TrieNode n) {
      result.addAll(n.words);
      for (final child in n.children.values) {
        collect(child);
      }
    }

    collect(node);
    return result;
  }
}

class _TrieNode {
  final Map<String, _TrieNode> children = {};
  final List<String> words = [];
}

/// Yazılırken kelime önerisi üretir. Öneriler şu sırayla gelir:
///   1. Kullanıcının en sık yazdığı kelimeler (sayıya göre, eşitlikte alfabetik)
///   2. Türkçe sözlükteki kelimeler (alfabetik)
/// Aynı kelime iki kez gösterilmez; önek zaten tam kelimeyse o kelime önerilmez.
class SuggestionService {
  SuggestionService({WordTrie? dictionary, Map<String, int>? usage})
    : _dictionary = dictionary ?? WordTrie(),
      _usage = usage ?? <String, int>{};

  static const String dictionaryAsset = 'assets/dictionary/tr_words.txt';
  static const String shiftSuccessorsAsset =
      'assets/dictionary/shift_successors.json';
  static const String usagePrefsKey = 'suggestion_word_usage_v1';
  static const int maxSuggestions = 5;
  static const int minPrefixLength = 2;

  static final RegExp _slashTermPattern = RegExp(
    r'[\p{L}\p{M}\p{N}]+(?:/[\p{L}\p{M}\p{N}]+)+',
    unicode: true,
  );

  final WordTrie _dictionary;
  final Map<String, int> _usage;

  /// Sözlük dosyasını uygulama paketinden yükler (bir kez çağrılmalı).
  Future<void> loadDictionary() async {
    final text = await rootBundle.loadString(dictionaryAsset);
    addDictionaryWords(text.split('\n'));
  }

  /// Vardiya raporu sözlüğündeki "/" içeren teknik ifadeleri ("B/C", "LH/RH",
  /// "W/O" vb.) tamamlama sözlüğüne ekler.
  Future<void> loadShiftTerms() async {
    final jsonStr = await rootBundle.loadString(shiftSuccessorsAsset);
    addShiftSuccessorsJson(jsonStr);
  }

  /// `shift_successors.json` içeriğinden "/" içeren teknik ifadeleri ayıklayıp
  /// sözlüğe ekler (dosya yolu gibi "_" içeren uzun dizgeler dışarıda tutulur).
  void addShiftSuccessorsJson(String jsonStr) {
    final decoded = jsonDecode(jsonStr) as Map<String, dynamic>;
    final terms = <String>{};
    void collectFrom(String token) {
      if (token.contains('_')) return;
      for (final match in _slashTermPattern.allMatches(token)) {
        terms.add(match.group(0)!);
      }
    }

    decoded.forEach((key, value) {
      collectFrom(key);
      for (final entry in value as List<dynamic>) {
        collectFrom((entry as Map<String, dynamic>)['next'] as String);
      }
    });
    addDictionaryWords(terms);
  }

  /// Satır satır kelime ekler; boş satırlar ve '#' ile başlayan yorumlar atlanır.
  void addDictionaryWords(Iterable<String> lines) {
    for (final raw in lines) {
      final word = TurkishText.toLower(raw.trim());
      if (word.isEmpty || word.startsWith('#')) continue;
      _dictionary.insert(word);
    }
  }

  /// Kaydedilmiş kullanım sayaçlarını yükler. Bellekte zaten biriken sayaçlarla
  /// toplanır, böylece yükleme ile kayıt yarışsa bile veri kaybolmaz.
  Future<void> loadUsage() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(usagePrefsKey);
      if (raw == null) return;
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      decoded.forEach((word, count) {
        final n = (count as num).toInt();
        _usage.update(word, (v) => v + n, ifAbsent: () => n);
      });
    } catch (_) {
      // Bozuk ya da okunamayan geçmiş yok sayılır; öneriler sözlükten gelir.
    }
  }

  /// [before] → [after] düzenlemesinde eklenen kelimeleri kullanım sayacına işler.
  /// Yalnızca YENİ eklenen kelimeler sayılır (aynı metin tekrar kaydedilince
  /// sayılar şişmez).
  Future<void> recordEdit({required String before, required String after}) async {
    final oldCounts = _countWords(before);
    final newCounts = _countWords(after);
    var changed = false;
    newCounts.forEach((word, count) {
      final delta = count - (oldCounts[word] ?? 0);
      if (delta > 0) {
        _usage.update(word, (v) => v + delta, ifAbsent: () => delta);
        changed = true;
      }
    });
    if (changed) await _save();
  }

  /// [prefix] ile başlayan kelimeleri öneri sırasıyla döndürür.
  /// Standart kelimeler için en az [minPrefixLength] karakter aranır; "/" gibi
  /// harf olarak geçmeyen sembol içeren ifadelerde (ör. "b/c") bu sınır yok
  /// sayılır.
  List<String> suggest(String prefix) {
    final folded = TurkishText.foldKey(prefix.trim());
    if (folded.isEmpty) return const [];
    final allowStandardWords = folded.length >= minPrefixLength;

    final seen = <String>{};
    final results = <String>[];

    // Yalnızca önekle başlayan, tam kelimeden farklı ve daha önce
    // eklenmemiş kelimeler kabul edilir.
    bool accept(String word) {
      if (!allowStandardWords && !TurkishText.hasNonLetterSymbol(word)) {
        return false;
      }
      final key = TurkishText.foldKey(word);
      return key != folded && key.startsWith(folded) && seen.add(key);
    }

    final userEntries = _usage.entries.toList()
      ..sort((a, b) {
        final byCount = b.value.compareTo(a.value);
        return byCount != 0 ? byCount : TurkishText.compareTr(a.key, b.key);
      });
    for (final entry in userEntries) {
      if (results.length >= maxSuggestions) return results;
      if (accept(entry.key)) results.add(entry.key);
    }

    final rawDictionaryWords = _dictionary.wordsWithPrefix(folded);
    final dictionaryWords = allowStandardWords
        ? rawDictionaryWords
        : rawDictionaryWords.where(TurkishText.hasNonLetterSymbol).toList();
    dictionaryWords.sort(TurkishText.compareTr);
    for (final word in dictionaryWords) {
      if (results.length >= maxSuggestions) break;
      if (accept(word)) results.add(word);
    }
    return results;
  }

  static Map<String, int> _countWords(String text) {
    final counts = <String, int>{};
    for (final word in TurkishText.words(text)) {
      // Tek harfli parçalar (ör. "a", "ı") öneri değeri taşımaz.
      if (word.length < 2) continue;
      counts.update(word, (v) => v + 1, ifAbsent: () => 1);
    }
    return counts;
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(usagePrefsKey, jsonEncode(_usage));
    } catch (_) {
      // Kaydedilemezse öğrenilen kelimeler yalnızca bu oturumda geçerli kalır.
    }
  }
}
