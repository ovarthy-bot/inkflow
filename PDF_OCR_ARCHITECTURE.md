# Inkflow – Optimize PDF OCR / Index Mimarisi

## Akış

```text
PDF import/open
   │
   ├─ SHA-256 (compute / worker isolate)
   │
   ├─ Local hash cache
   │      └─ hit → hazır
   │
   ├─ Google Drive appDataFolder + appProperties hash sorgusu
   │      └─ hit → JSONL indir → local chunk cache → hazır
   │
   ├─ Text-layer extraction (compute / worker isolate)
   │      ├─ anlamlı text ≥ eşik → JSONL → 10 sayfalık local chunks → hazır
   │      └─ text yok → OCR
   │
   └─ OCR
          ├─ PDF sayfası tek tek render
          ├─ JPEG geçici dosya
          ├─ OCR worker isolate
          │    ├─ Android/iOS: Google ML Kit Text Recognition
          │    └─ Windows: Windows.Media.Ocr backend
          ├─ sayfa sonucu local chunk buffer
          ├─ her 10 sayfada JSONL chunk flush
          └─ tamamlanınca Drive'a arka planda JSONL upload
```

## Bellek stratejisi

- OCR hiçbir zaman 800 sayfanın tamamını rasterize edip bellekte tutmaz.
- Tek sayfa render edilir ve iş bittikten sonra geçici JPEG silinir.
- Render çözünürlüğü yaklaşık 4 megapiksel üst sınırına göre hesaplanır.
- OCR sonucu 10 sayfalık JSONL chunk'larına yazılır; `chunkBlocks.clear()` ile referanslar bırakılır.
- Text-layer extraction da tüm satırları ana isolate'ta biriktirmez; worker doğrudan geçici JSONL'ye akıtır.
- Dart VM için manuel GC çağrısı kullanılmaz; kararlı Dart API'siyle zorunlu GC tetiklemek yerine nesne kapsamları küçültülür ve event loop'a kontrol verilir.

## Isolate modeli

`PdfTextIndexService` ana orkestratördür.

`PdfHashService.sha256File()` `compute()` kullanır.

Text-layer extraction `compute()` ile ayrı isolate'ta yapılır.

OCR için uzun ömürlü bir worker `Isolate` kullanılır. Android/iOS tarafında `BackgroundIsolateBinaryMessenger.ensureInitialized(RootIsolateToken)` çağrılır. Timeout veya worker hatasında isolate öldürülüp yeniden başlatılır.

## Platform OCR abstraction

`lib/services/pdf_ocr/ocr_service.dart`

- Android/iOS → `google_mlkit_text_recognition`
- Windows → mevcut `Windows.Media.Ocr` backend'i (`lib/utils/windows_ocr_text_backend.dart`)

Dart'ın conditional import sistemi işletim sistemi adına göre Android/iOS/Windows ayrımı yapmadığından, native IO servisinde `Platform.isAndroid / isIOS / isWindows` ile backend seçilir. Üst katman yalnızca `OcrService` arabirimini bilir.

## Google Drive cache

OCR index dosyası `appDataFolder` altında tutulur.

Drive dosyasının `appProperties` alanlarında:

- `inkflowPdfHash`
- `inkflowOcrSchema`
- `inkflowPageCount`
- `inkflowOcrSource`

alanları kullanılır.

Sorgu hash üzerinden yapılır. Cache indirildiğinde local chunk'lara aktarılır; böylece uygulama sonraki aramalarda Drive'a sürekli erişmez.

## Hata yönetimi

- Hash / extraction / render / OCR işlemlerinde timeout veya exception yakalanır.
- Render/OCR sayfa bazında bir kez düşük çözünürlükle retry edilir.
- OCR timeout'unda worker isolate reset edilir.
- Drive timeout/auth/ağ hataları ana OCR akışını bozmaz.
- Local index atomic temp-file rename ile yazılır.
- Bir JSONL satırı bozuksa diğer satırlar okunmaya devam eder.

## UI progress

`CanvasWidget` PDF açıldığında index hazırlamasını `unawaited()` ile başlatır. Sağ üstte küçük bir badge gösterilir:

`OCR %45`

Kullanıcı PDF üzerinde scroll/çizim gibi işlemlere devam edebilir.

## Önemli platform notu

Flutter SDK bu geliştirme ortamında kurulu olmadığı için proje üzerinde `flutter analyze`, `flutter test` veya gerçek Android/iOS/Windows cihaz çalıştırması yapılamadı. Statik dosya/import kontrolleri yapıldı. Özellikle Google ML Kit'in background isolate üzerindeki gerçek cihaz davranışı Android ve iOS'ta build + runtime test ile doğrulanmalıdır.
