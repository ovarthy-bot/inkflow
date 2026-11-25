import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/models/inknote_model.dart';
import '../data/models/note_tag.dart';
import '../services/suggestion/shift_successor_service.dart';
import '../services/suggestion/turkish_text.dart';
import 'note_providers.dart';
import 'tag_provider.dart';

/// "Vardiya raporu" etiketinin adı (büyük/küçük harf ve Türkçe aksan farkı
/// gözetmeksizin eşleşir — bkz. [TurkishText.foldKey]). Kullanıcı bu adda bir
/// etiket oluşturup geçmiş vardiya raporu notlarını onunla işaretlediğinde, bu
/// notların metni "sonraki kelime" sözlüğüne otomatik olarak dahil edilir.
const String _vardiyaRaporuTagKey = 'vardiya raporu';

bool _isVardiyaRaporuTag(NoteTag tag) =>
    TurkishText.foldKey(tag.name.trim()) == _vardiyaRaporuTagKey;

/// Bir notun "sonraki kelime" sözlüğüne katkısı olacak düz metni: el
/// yazısından tanınan metin ([InknoteModel.content]) + tüm metin kutuları +
/// tüm yapılacaklar/liste satırları. Bloklar sayfada farklı sırada
/// olabilir ama bu zararsızdır — bigram sayımı yalnızca her BLOĞUN KENDİ
/// İÇİNDEKİ kelime sırasına bakar (bkz. ShiftSuccessorBuilder.buildSuccessors:
/// her döküman ayrı tokenize edilir, bloklar arasında sahte bigram oluşmaz).
String _noteCorpusText(InknoteModel note) {
  final parts = <String>[
    note.content,
    for (final t in note.texts) t.text,
    for (final c in note.checklists)
      for (final r in c.rows) r.text,
  ];
  return parts.where((s) => s.trim().isNotEmpty).join('\n');
}

/// Uygulama genelinde tek bir "sonraki kelime" servisi. Bundled
/// `shift_successors.json` (geçmiş e-posta raporları, bkz. README.md) arka
/// planda bir kez yüklenir; AYRICA kullanıcının "vardiya raporu" etiketli
/// notları değiştikçe (not eklenir/düzenlenir/silinir veya etiket
/// yeniden adlandırılır/silinir) bu notlardan çıkarılan metin otomatik olarak
/// aynı servise birleştirilir — elle script çalıştırmaya gerek yoktur. Bu veri
/// üretimi, önerinin Ayarlar'da gösterilip gösterilmemesinden (bkz.
/// AppSettings.isVardiyaRaporuEnabled) BAĞIMSIZ olarak her zaman çalışır ki
/// özellik tekrar açıldığında sözlük zaten güncel olsun.
final shiftSuccessorServiceProvider = Provider<ShiftSuccessorService>((ref) {
  final service = ShiftSuccessorService();
  unawaited(_loadShiftSuccessorData(service));

  Timer? rebuildTimer;

  void rebuildFromNotes() {
    final tagIds = {
      for (final tag in ref.read(tagsProvider))
        if (_isVardiyaRaporuTag(tag)) tag.id,
    };
    final documents = tagIds.isEmpty
        ? const <String>[]
        : [
            for (final note in ref.read(notesProvider))
              if (note.tags.any(tagIds.contains)) _noteCorpusText(note),
          ];
    service.loadFromNoteDocuments(documents);
  }

  // Her tuş vuruşunda notesProvider state'i değiştiğinden (bkz.
  // NotesNotifier.updateNote), yeniden hesaplama kısa bir süre (yazma
  // bitene kadar) ertelenir — NotesNotifier'ın kendi kayıt debounce'uyla
  // aynı desen (bkz. _saveDelay).
  void scheduleRebuild() {
    rebuildTimer?.cancel();
    rebuildTimer = Timer(const Duration(milliseconds: 1500), rebuildFromNotes);
  }

  rebuildFromNotes();
  ref.listen(notesProvider, (_, _) => scheduleRebuild());
  ref.listen(tagsProvider, (_, _) => scheduleRebuild());
  ref.onDispose(() => rebuildTimer?.cancel());

  return service;
});

Future<void> _loadShiftSuccessorData(ShiftSuccessorService service) async {
  try {
    await service.loadDictionary();
  } catch (_) {
    // Sözlük dosyası okunamazsa (ör. henüz üretilmemiş) yalnızca notlardan
    // türetilen dinamik veriyle devam edilir.
  }
}
