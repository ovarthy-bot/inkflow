import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// VARDİYA RAPORU modunda kelime öneri çubuğunda gösterilen, kullanıcının
/// kendi tanımladığı kısayol → tam metin eşleşmesi (örn. "FLO" yazılınca
/// "FLOOR PANELLER" önerilir). [key] ile [phrase] bağımsızdır: çoğu durumda
/// phrase, key ile başlar ("FLO"/"FLOOR PANELLER") ama bu zorunlu değildir
/// (örn. "GALLEY"/"YENİDEN KONUMLANDIRILDI." gibi key'in kendisi tam bir
/// kelime olup phrase'in onunla başlamadığı durumlar da desteklenir).
///
/// Aynı [key] için birden fazla kayıt olabilir (örn. iki farklı "KAP"
/// girdisi); öneri çubuğunda hepsi ayrı birer öneri olarak gösterilir.
class PhraseSnippet {
  const PhraseSnippet({required this.key, required this.phrase});

  final String key;
  final String phrase;

  Map<String, dynamic> toJson() => {'key': key, 'phrase': phrase};

  factory PhraseSnippet.fromJson(Map<String, dynamic> json) => PhraseSnippet(
    key: json['key'] as String,
    phrase: json['phrase'] as String,
  );
}

/// Uygulamanın ilk çalıştırmasında (kayıtlı liste yoksa) tanımlı gelen
/// örnek kısayollar — kullanıcının kendi talebiyle eklendi.
const List<PhraseSnippet> _defaultPhraseSnippets = [
  PhraseSnippet(key: 'FLO', phrase: 'FLOOR PANELLER'),
  PhraseSnippet(key: 'BLA', phrase: 'BLANKETLER TOPLANABİLİR'),
  PhraseSnippet(key: 'YAP', phrase: 'YAPISAL INSPECTION TAMAMLANDI.'),
  PhraseSnippet(key: 'GAL', phrase: 'GALLEY'),
  PhraseSnippet(key: 'LAV', phrase: 'LAVATORY'),
  PhraseSnippet(key: 'KAP', phrase: 'KAPLAMA'),
  PhraseSnippet(
    key: 'KAP',
    phrase:
        'KAPLAMA NRC LERI GEREĞİ SÖKÜLEN MALZEMELER BOYA ATL. TESLİM EDİLDİ.',
  ),
  PhraseSnippet(key: 'DEPO', phrase: 'DEPODAN ÇEKİLDİ.'),
  PhraseSnippet(
    key: 'UYGU',
    phrase: 'UYGULANMAYA BAŞLANDI. DEVAM EDİLECEK.',
  ),
  PhraseSnippet(key: 'UYGU', phrase: 'UYGULANIP KAPATILDI.'),
  PhraseSnippet(key: 'SON', phrase: 'SON KONTROL YAPILIP KAPATILDI.'),
  PhraseSnippet(key: 'GALLEY', phrase: 'YENİDEN KONUMLANDIRILDI.'),
];

class PhraseSnippetNotifier extends Notifier<List<PhraseSnippet>> {
  static const String _prefsKey = 'phrase_snippets_v1';

  @override
  List<PhraseSnippet> build() {
    _load();
    return _defaultPhraseSnippets;
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw == null) return; // İlk çalıştırma: varsayılanlar korunur.
      final decoded = jsonDecode(raw) as List<dynamic>;
      state = decoded
          .map((e) => PhraseSnippet.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      // Bozuk kayıt: varsayılan listeyle devam edilir.
    }
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _prefsKey,
      jsonEncode(state.map((s) => s.toJson()).toList()),
    );
  }

  Future<void> add(PhraseSnippet snippet) async {
    state = [...state, snippet];
    await _save();
  }

  Future<void> updateAt(int index, PhraseSnippet snippet) async {
    if (index < 0 || index >= state.length) return;
    final next = [...state];
    next[index] = snippet;
    state = next;
    await _save();
  }

  Future<void> removeAt(int index) async {
    if (index < 0 || index >= state.length) return;
    final next = [...state]..removeAt(index);
    state = next;
    await _save();
  }
}

final phraseSnippetProvider =
    NotifierProvider<PhraseSnippetNotifier, List<PhraseSnippet>>(() {
      return PhraseSnippetNotifier();
    });
