InkFlow PDF arama takılma düzeltmesi
====================================

Bu paketteki dosyaları projenizin aynı yollarına kopyalayın:

  lib/services/pdf_text_extract_worker.dart   (YENİ dosya)
  lib/services/pdf_text_index_service.dart
  lib/ui/widgets/canvas_widget.dart
  lib/utils/windows_ocr_text_backend.dart
  lib/utils/windows_ocr_helper.dart

Sonra Windows ve Android için yeniden derleyin:

  flutter run -d windows
  flutter run -d android

Ne düzeldi
----------
OCR'lı (taranmış) PDF'lerde Syncfusion findText/extractTextLines UI
iş parçacığında dakikalarca asılı kalıyordu. "Aranıyor..." bir daha
bitmiyordu.

Artık:
- Metin çıkarma ayrı isolate + zaman aşımı (2 sayfa ~6 sn)
- Takılırsa ekranda zaten görünen sayfa görselleriyle OCR
- pdfx belgesi paylaşılmadığı için kilitlenme yok
- Arama kapatılınca spinner temizlenir
- Sonraki aramalar önbellekten anında çalışır
