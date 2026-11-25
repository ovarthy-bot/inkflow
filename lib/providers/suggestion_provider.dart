import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/suggestion/suggestion_service.dart';

/// Uygulama genelinde tek bir kelime öneri servisi. Sözlük ve kullanıcı geçmişi
/// ilk okunduğunda arka planda yüklenir; yüklenene kadar öneri boş döner.
final suggestionServiceProvider = Provider<SuggestionService>((ref) {
  final service = SuggestionService();
  unawaited(_loadSuggestionData(service));
  return service;
});

Future<void> _loadSuggestionData(SuggestionService service) async {
  try {
    await service.loadDictionary();
  } catch (_) {
    // Sözlük dosyası okunamazsa yalnızca kullanıcı geçmişinden öneri çıkar.
  }
  try {
    await service.loadShiftTerms();
  } catch (_) {
    // Vardiya sözlüğü okunamazsa genel sözlük ve kullanıcı geçmişiyle devam edilir.
  }
  await service.loadUsage();
}
