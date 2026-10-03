
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdfx/pdfx.dart' as pdfx;
import 'package:syncfusion_flutter_pdf/pdf.dart' as sync_pdf;

import '../../data/models/ocr_text_block.dart';
import 'drive_ocr_cache_repository.dart';
import 'ocr_service.dart';
import 'pdf_hash_service.dart';
import 'pdf_index_store.dart';
import 'pdf_ocr_models.dart';

class PdfOcrCancelled implements Exception {
  const PdfOcrCancelled();
}

class PdfTextIndexService {
  static const int chunkSize = 10;
  static const Duration _renderTimeout = Duration(seconds: 35);
  static const Duration _ocrTimeout = Duration(seconds: 60);
  /// Metin katmanı extraction compute işlemi için üst sınır.
  static const Duration _textExtractionTimeout = Duration(seconds: 15);

  final PdfIndexStore _store;
  final DriveOcrCacheRepository _driveCache;
  final OcrService _ocrService;

  final Map<String, Future<PdfIndexManifest>> _inFlight = {};

  PdfTextIndexService({
    required DriveOcrCacheRepository driveCache,
    PdfIndexStore? store,
    OcrService? ocrService,
  })  : _driveCache = driveCache,
        _store = store ?? PdfIndexStore(),
        _ocrService = ocrService ?? createPlatformOcrService();

  // ────────────────────────────────────────────────────────────────────────────
  // ensureIndexed: text-layer varsa index'le, yoksa OCR ile index'le.
  // Cache (yerel + Drive) bulunamazsa extract → gerekirse OCR → yaz.
  // ────────────────────────────────────────────────────────────────────────────

  Future<PdfIndexManifest> ensureIndexed({
    required String pdfPath,
    required pdfx.PdfDocument pdfxDoc,
    required int pageCount,
    void Function(PdfOcrProgress progress)? onProgress,
  }) {
    return _inFlight.putIfAbsent(
      pdfPath,
      () => _ensureIndexed(
        pdfPath: pdfPath,
        pdfxDoc: pdfxDoc,
        pageCount: pageCount,
        onProgress: onProgress,
      ).whenComplete(() => _inFlight.remove(pdfPath)),
    );
  }

  Future<PdfIndexManifest> _ensureIndexed({
    required String pdfPath,
    required pdfx.PdfDocument pdfxDoc,
    required int pageCount,
    void Function(PdfOcrProgress progress)? onProgress,
  }) async {
    final safePageCount = math.max(1, pageCount);

    onProgress?.call(
      const PdfOcrProgress(
        phase: PdfOcrPhase.localCache,
        message: 'Yerel OCR önbelleği kontrol ediliyor…',
      ),
    );

    final localHash = await PdfHashService.sha256File(pdfPath);
    onProgress?.call(
      PdfOcrProgress(
        phase: PdfOcrPhase.localCache,
        message: 'PDF hash doğrulandı.',
        pdfHash: localHash,
      ),
    );

    final localManifest = await _store.readManifest(localHash);
    if (localManifest != null &&
        localManifest.pageCount == safePageCount &&
        localManifest.chunkCount > 0) {
      onProgress?.call(
        PdfOcrProgress(
          phase: PdfOcrPhase.ready,
          completedPages: safePageCount,
          totalPages: safePageCount,
          message: 'Yerel önbellekten hazır.',
          pdfHash: localHash,
        ),
      );
      return localManifest;
    }

    onProgress?.call(
      PdfOcrProgress(
        phase: PdfOcrPhase.driveCache,
        message: 'Google Drive OCR önbelleği kontrol ediliyor…',
        pdfHash: localHash,
      ),
    );

    final remoteFile = await _driveCache.findAndDownload(
      localHash,
      expectedPageCount: safePageCount,
    );
    if (remoteFile != null) {
      try {
        await _store.importJsonl(
          localHash,
          remoteFile,
          pageCount: safePageCount,
          chunkSize: chunkSize,
          sourceName: 'drive',
        );

        final remoteManifest = await _store.readManifest(localHash);
        if (remoteManifest != null) {
          onProgress?.call(
            PdfOcrProgress(
              phase: PdfOcrPhase.ready,
              completedPages: safePageCount,
              totalPages: safePageCount,
              message: 'Google Drive önbelleğinden hazır.',
              pdfHash: localHash,
            ),
          );
          return remoteManifest;
        }
      } catch (_) {
        // Geçersiz/yarım Drive cache'i lokal extraction ile yeniden oluştur.
      } finally {
        await _deleteQuietly(remoteFile);
      }
    }

    await _store.reset(localHash);

    // ──────────────────────────────────────────────────────────────────────
    // TEXT LAYER EXTRACTION
    // Syncfusion PdfTextExtractor ile mevcut text-layer'ı oku.
    // Eski heuristik (totalTextLength < pageCount * 100) kaldırıldı.
    // Artık yalnızca gerçek metin bloğu bulunup bulunmadığına bakılır.
    // ──────────────────────────────────────────────────────────────────────

    onProgress?.call(
      PdfOcrProgress(
        phase: PdfOcrPhase.textReading,
        totalPages: safePageCount,
        message: 'PDF metni okunuyor…',
        pdfHash: localHash,
      ),
    );

    final tempDir = await getTemporaryDirectory();
    final extractedTextFile = File(
      p.join(
        tempDir.path,
        'inkflow_text_layer_${DateTime.now().microsecondsSinceEpoch}.jsonl',
      ),
    );

    bool hasAnyTextBlocks = false;
    try {
      final inspection = await compute(
        _extractPdfTextToJsonl,
        <String>[pdfPath, extractedTextFile.path],
      ).timeout(_textExtractionTimeout);
      final blockCount = inspection['blockCount'] as int? ?? 0;
      hasAnyTextBlocks = blockCount > 0;
    } catch (_) {
      // Metin extraction başarısızsa veya zaman aşımına uğrarsa; taranmış PDF varsay.
      hasAnyTextBlocks = false;
    }

    if (hasAnyTextBlocks) {
      try {
        await _store.importJsonl(
          localHash,
          extractedTextFile,
          pageCount: safePageCount,
          chunkSize: chunkSize,
          sourceName: 'text',
        );
      } finally {
        await _deleteQuietly(extractedTextFile);
      }

      final manifest = await _store.readManifest(localHash);
      if (manifest == null) {
        throw StateError('Text layer index manifest oluşturulamadı.');
      }

      // Text layer da yeni bir index üretimidir; aynı hash ile Drive cache'e
      // arka planda kaydedilir.
      try {
        final exportFile = await _store.exportJsonl(localHash);
        unawaited(
          _driveCache
              .upload(
                pdfHash: localHash,
                jsonlFile: exportFile,
                pageCount: safePageCount,
                source: 'text',
              )
              .whenComplete(() => _deleteQuietly(exportFile)),
        );
      } catch (_) {
        // Local index hazır; Drive cache opsiyoneldir.
      }

      onProgress?.call(
        PdfOcrProgress(
          phase: PdfOcrPhase.ready,
          completedPages: safePageCount,
          totalPages: safePageCount,
          message: 'PDF text layer index hazır.',
          pdfHash: localHash,
        ),
      );
      return manifest;
    }

    // Text extraction boş/önemsiz çıktı verdi: OCR'ı sayfa sayfa çalıştır.
    await _deleteQuietly(extractedTextFile);
    await _store.reset(localHash);
    onProgress?.call(
      PdfOcrProgress(
        phase: PdfOcrPhase.ocr,
        completedPages: 0,
        totalPages: safePageCount,
        message: 'Metin katmanı bulunamadı. OCR başlatıldı.',
        pdfHash: localHash,
      ),
    );

    int chunkIndex = 0;
    final chunkBlocks = <Map<String, dynamic>>[];
    int completedPages = 0;

    try {
      for (int pageIndex = 0; pageIndex < safePageCount; pageIndex++) {
        final pageBlocks = await _processOnePage(
          pdfxDoc: pdfxDoc,
          pdfHash: localHash,
          pageIndex: pageIndex,
        );
        chunkBlocks.addAll(
          pageBlocks.map((block) => block.toJson()),
        );
        completedPages++;

        onProgress?.call(
          PdfOcrProgress(
            phase: PdfOcrPhase.ocr,
            completedPages: completedPages,
            totalPages: safePageCount,
            message: 'OCR %${(completedPages * 100 / safePageCount).round()}',
            pdfHash: localHash,
          ),
        );

        if ((pageIndex + 1) % chunkSize == 0) {
          if (chunkBlocks.isNotEmpty) {
            await _store.writeChunk(localHash, chunkIndex++, chunkBlocks);
            chunkBlocks.clear();
          }
        }

        // GC'yi elle tetiklemek yerine scope'u küçültüyor ve event loop'a
        // kontrolü geri veriyoruz. Dart VM gerekli koleksiyonları otomatik yapar.
        await Future<void>.delayed(Duration.zero);
      }

      if (chunkBlocks.isNotEmpty) {
        await _store.writeChunk(localHash, chunkIndex++, chunkBlocks);
        chunkBlocks.clear();
      }

      if (chunkIndex == 0) {
        // OCR tamamlandı ama metin yok. Yine de searchable empty index olarak
        // bir chunk oluşturmak sonraki açılışlarda gereksiz OCR'ı önler.
        await _store.writeChunk(localHash, 0, const []);
        chunkIndex = 1;
      }

      final manifest = PdfIndexManifest(
        schemaVersion: PdfIndexStore.schemaVersion,
        pdfHash: localHash,
        source: 'ocr',
        pageCount: safePageCount,
        chunkSize: chunkSize,
        chunkCount: chunkIndex,
        createdAt: DateTime.now().toUtc(),
      );
      await _store.writeManifest(manifest);

      // Drive upload UI'ı beklemez.
      try {
        final exportFile = await _store.exportJsonl(localHash);
        unawaited(
          _driveCache
              .upload(
                pdfHash: localHash,
                jsonlFile: exportFile,
                pageCount: safePageCount,
                source: 'ocr',
              )
              .whenComplete(() => _deleteQuietly(exportFile)),
        );
      } catch (_) {
        // Local index hazır; Drive cache opsiyoneldir.
      }

      onProgress?.call(
        PdfOcrProgress(
          phase: PdfOcrPhase.ready,
          completedPages: safePageCount,
          totalPages: safePageCount,
          message: 'OCR tamamlandı.',
          pdfHash: localHash,
        ),
      );
      return manifest;
    } catch (e) {
      onProgress?.call(
        PdfOcrProgress(
          phase: PdfOcrPhase.error,
          completedPages: completedPages,
          totalPages: safePageCount,
          message: _friendlyError(e),
          pdfHash: localHash,
        ),
      );
      rethrow;
    }
  }

  Future<int> _writeTextChunks({
    required String pdfHash,
    required List<Map<String, dynamic>> blocks,
    required int pageCount,
  }) async {
    int chunkIndex = 0;
    final grouped = <int, List<Map<String, dynamic>>>{};

    for (final block in blocks) {
      final page = (block['page'] as num?)?.toInt() ?? 0;
      final group = page ~/ chunkSize;
      (grouped[group] ??= <Map<String, dynamic>>[]).add(block);
    }

    for (int group = 0; group < (pageCount + chunkSize - 1) ~/ chunkSize; group++) {
      await _store.writeChunk(
        pdfHash,
        chunkIndex++,
        grouped[group] ?? const <Map<String, dynamic>>[],
      );
    }

    return chunkIndex;
  }

  Future<List<OcrTextBlock>> _processOnePage({
    required pdfx.PdfDocument pdfxDoc,
    required String pdfHash,
    required int pageIndex,
  }) async {
    Object? lastError;
    StackTrace? lastStack;

    final page = await pdfxDoc.getPage(pageIndex + 1);
    try {
      final sourceWidth = page.width;
      final sourceHeight = page.height;

      // Yaklaşık 4 MP üst sınırı. Böylece A4/Letter 2x civarında kalırken
      // çok büyük raster sayfalarda ani RAM sıçraması önlenir.
      final baseWidth = sourceWidth;
      final baseHeight = sourceHeight;
      final maxPixels = 4_000_000.0;
      double scale = 2.0;
      final estimatedPixels = baseWidth * baseHeight * scale * scale;
      if (estimatedPixels > maxPixels) {
        scale = math.sqrt(maxPixels / (baseWidth * baseHeight));
        scale = scale.clamp(0.9, 2.0);
      }

      for (int attempt = 0; attempt < 2; attempt++) {
        try {
          final effectiveScale = attempt == 0 ? scale : math.min(scale, 1.25);
          final rendered = await page
              .render(
                width: (baseWidth * effectiveScale).roundToDouble(),
                height: (baseHeight * effectiveScale).roundToDouble(),
                format: pdfx.PdfPageImageFormat.jpeg,
                quality: attempt == 0 ? 88 : 76,
                backgroundColor: '#FFFFFF',
              )
              .timeout(_renderTimeout);

          if (rendered == null) {
            throw StateError('PDF sayfası rasterize edilemedi: ${pageIndex + 1}');
          }

          final tempDir = await getTemporaryDirectory();
          final imageFile = File(
            p.join(
              tempDir.path,
              'inkflow_ocr_${pdfHash}_p${pageIndex}_${DateTime.now().microsecondsSinceEpoch}.jpg',
            ),
          );

          try {
            await imageFile.writeAsBytes(rendered.bytes, flush: true);
            final raw = await _ocrService.recognizeImageFile(
              imageFile.path,
              imageWidth: rendered.width ?? 0,
              imageHeight: rendered.height ?? 0,
              timeout: _ocrTimeout,
            );

            final imageWidth = raw.imageWidth > 0
                ? raw.imageWidth
                : (rendered.width ?? 1);
            final imageHeight = raw.imageHeight > 0
                ? raw.imageHeight
                : (rendered.height ?? 1);

            return [
              for (final line in raw.blocks)
                OcrTextBlock(
                  text: line.text,
                  bounds: Rect.fromLTRB(
                    line.bounds.left *
                        (sourceWidth / math.max(1, imageWidth)),
                    line.bounds.top *
                        (sourceHeight / math.max(1, imageHeight)),
                    line.bounds.right *
                        (sourceWidth / math.max(1, imageWidth)),
                    line.bounds.bottom *
                        (sourceHeight / math.max(1, imageHeight)),
                  ),
                  pageIndex: pageIndex,
                  pageWidth: sourceWidth,
                  pageHeight: sourceHeight,
                ),
            ];
          } finally {
            await _deleteQuietly(imageFile);
            // rendered.bytes kapsam dışına çıktığında serbest bırakılabilir.
          }
        } catch (e, st) {
          lastError = e;
          lastStack = st;

          // Timeout / memory pressure sonrası daha düşük raster çözünürlükle
          // bir kez daha dene. OOM sonrası agresif retry yapılmaz.
          if (e is OutOfMemoryError && attempt == 1) {
            rethrow;
          }
          if (attempt == 1) rethrow;

          await Future<void>.delayed(const Duration(milliseconds: 120));
        }
      }
    } finally {
      await page.close();
    }

    Error.throwWithStackTrace(
      lastError ?? StateError('OCR sayfası işlenemedi: $pageIndex'),
      lastStack ?? StackTrace.current,
    );
  }

  Future<void> dispose() => _ocrService.dispose();

  Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  String _friendlyError(Object error) {
    if (error is TimeoutException) {
      return 'OCR zaman aşımına uğradı; işlem sonlandırıldı.';
    }
    if (error is OutOfMemoryError) {
      return 'Bellek yetersizliği nedeniyle OCR durduruldu.';
    }
    return 'OCR hatası: $error';
  }

  static int _meaningfulCharacterCount(String value) {
    return value.replaceAll(RegExp(r'\s+'), '').length;
  }

  // ────────────────────────────────────────────────────────────────────────────
  // SEARCH — Hem Android hem Windows için ortak, tek giriş noktası.
  //
  // Akış:
  //   1. Text-layer index zaten hazırsa → normalize+string search
  //   2. Sonuç bulunursa veya kaynak text-layer ise → sonuç döndür
  //   3. Text-layer aramada sonuç yoksa → OCR fallback çalıştır, tekrar ara
  //
  // findText() KULLANILMAZ — tüm arama normalize-edilmiş cache üzerinden yapılır.
  // ────────────────────────────────────────────────────────────────────────────

  Future<List<OcrTextBlock>> search({
    required String pdfPath,
    required pdfx.PdfDocument pdfxDoc,
    required int pageCount,
    required String query,
    void Function(PdfOcrProgress progress)? onProgress,
  }) async {
    // 1. Index'i oluştur (cache varsa hızlı döner).
    final manifest = await ensureIndexed(
      pdfPath: pdfPath,
      pdfxDoc: pdfxDoc,
      pageCount: pageCount,
      onProgress: onProgress,
    );

    final normalizedQuery = _normalize(query);
    if (normalizedQuery.isEmpty) return const [];

    // 2. "Aranıyor…" aşamasını bildir.
    onProgress?.call(
      PdfOcrProgress(
        phase: PdfOcrPhase.searching,
        completedPages: manifest.pageCount,
        totalPages: manifest.pageCount,
        message: 'Aranıyor…',
        pdfHash: manifest.pdfHash,
      ),
    );

    // 3. İlk arama: mevcut index üzerinden.
    final results = await _searchInIndex(manifest, normalizedQuery);

    // 4. Sonuç bulduysa VEYA kaynak zaten OCR ise → geri dön.
    //    text-layer'dan gelen index'te sonuç yoksa OCR fallback.
    if (results.isNotEmpty || manifest.source != 'text') {
      return results;
    }

    // 5. Text-layer'da sonuç bulunamadı — OCR fallback.
    //    Mevcut text-layer cache'ini sil ve OCR ile yeniden oluştur.
    final localHash = manifest.pdfHash;
    final safePageCount = math.max(1, pageCount);

    await _store.reset(localHash);
    // _inFlight'tan temizle ki ensureIndexed tekrar çalışabilsin.
    _inFlight.remove(pdfPath);

    onProgress?.call(
      PdfOcrProgress(
        phase: PdfOcrPhase.ocr,
        completedPages: 0,
        totalPages: safePageCount,
        message: 'Text layer\'da sonuç bulunamadı. OCR başlatıldı.',
        pdfHash: localHash,
      ),
    );

    // OCR index oluştur.
    final ocrManifest = await _buildOcrIndex(
      pdfPath: pdfPath,
      pdfxDoc: pdfxDoc,
      pdfHash: localHash,
      pageCount: safePageCount,
      onProgress: onProgress,
    );

    // 6. OCR index üzerinden tekrar ara.
    onProgress?.call(
      PdfOcrProgress(
        phase: PdfOcrPhase.searching,
        completedPages: safePageCount,
        totalPages: safePageCount,
        message: 'Aranıyor…',
        pdfHash: localHash,
      ),
    );

    return _searchInIndex(ocrManifest, normalizedQuery);
  }

  /// Mevcut index chunk'larında normalize-edilmiş arama.
  Future<List<OcrTextBlock>> _searchInIndex(
    PdfIndexManifest manifest,
    String normalizedQuery,
  ) async {
    final results = <OcrTextBlock>[];
    for (int chunk = 0; chunk < manifest.chunkCount; chunk++) {
      await for (final block in _store.readChunk(manifest.pdfHash, chunk)) {
        if (_normalize(block.text).contains(normalizedQuery)) {
          results.add(block);
        }
      }
      await Future<void>.delayed(Duration.zero);
    }
    return results;
  }

  /// Text-layer index zaten varken, OCR fallback olarak tam OCR index oluşturur.
  Future<PdfIndexManifest> _buildOcrIndex({
    required String pdfPath,
    required pdfx.PdfDocument pdfxDoc,
    required String pdfHash,
    required int pageCount,
    void Function(PdfOcrProgress progress)? onProgress,
  }) async {
    int chunkIndex = 0;
    final chunkBlocks = <Map<String, dynamic>>[];
    int completedPages = 0;

    try {
      for (int pageIndex = 0; pageIndex < pageCount; pageIndex++) {
        final pageBlocks = await _processOnePage(
          pdfxDoc: pdfxDoc,
          pdfHash: pdfHash,
          pageIndex: pageIndex,
        );
        chunkBlocks.addAll(
          pageBlocks.map((block) => block.toJson()),
        );
        completedPages++;

        onProgress?.call(
          PdfOcrProgress(
            phase: PdfOcrPhase.ocr,
            completedPages: completedPages,
            totalPages: pageCount,
            message: 'OCR %${(completedPages * 100 / pageCount).round()}',
            pdfHash: pdfHash,
          ),
        );

        if ((pageIndex + 1) % chunkSize == 0) {
          if (chunkBlocks.isNotEmpty) {
            await _store.writeChunk(pdfHash, chunkIndex++, chunkBlocks);
            chunkBlocks.clear();
          }
        }

        await Future<void>.delayed(Duration.zero);
      }

      if (chunkBlocks.isNotEmpty) {
        await _store.writeChunk(pdfHash, chunkIndex++, chunkBlocks);
        chunkBlocks.clear();
      }

      if (chunkIndex == 0) {
        await _store.writeChunk(pdfHash, 0, const []);
        chunkIndex = 1;
      }

      final manifest = PdfIndexManifest(
        schemaVersion: PdfIndexStore.schemaVersion,
        pdfHash: pdfHash,
        source: 'ocr',
        pageCount: pageCount,
        chunkSize: chunkSize,
        chunkCount: chunkIndex,
        createdAt: DateTime.now().toUtc(),
      );
      await _store.writeManifest(manifest);

      // Drive upload UI'ı beklemez.
      try {
        final exportFile = await _store.exportJsonl(pdfHash);
        unawaited(
          _driveCache
              .upload(
                pdfHash: pdfHash,
                jsonlFile: exportFile,
                pageCount: pageCount,
                source: 'ocr',
              )
              .whenComplete(() => _deleteQuietly(exportFile)),
        );
      } catch (_) {}

      onProgress?.call(
        PdfOcrProgress(
          phase: PdfOcrPhase.ready,
          completedPages: pageCount,
          totalPages: pageCount,
          message: 'OCR tamamlandı.',
          pdfHash: pdfHash,
        ),
      );
      return manifest;
    } catch (e) {
      onProgress?.call(
        PdfOcrProgress(
          phase: PdfOcrPhase.error,
          completedPages: completedPages,
          totalPages: pageCount,
          message: _friendlyError(e),
          pdfHash: pdfHash,
        ),
      );
      rethrow;
    }
  }

  String _normalize(String value) {
    return value
        .replaceAll(RegExp(r'[\u200B\u200C\u200D\uFEFF]'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .toLowerCase()
        .replaceAll('\u0131', 'i')
        .replaceAll('\u0307', '')
        .trim();
  }
}

/// Syncfusion PdfTextExtractor ile PDF text layer'ını JSONL dosyasına çıkarır.
/// compute() ile ayrı bir isolate'ta çalışır — UI thread'i bloklamaz.
///
/// Eski heuristik (totalTextLength < pageCount * 100) kaldırıldı.
/// Artık yalnızca gerçek text block sayısı raporlanır.
Future<Map<String, dynamic>> _extractPdfTextToJsonl(List<String> args) async {
  final path = args[0];
  final outputPath = args[1];
  final file = File(path);
  if (!await file.exists()) {
    throw FileSystemException('PDF bulunamadı', path);
  }

  final output = File(outputPath);
  final sink = output.openWrite();
  int blockCount = 0;

  final bytes = await file.readAsBytes();
  final document = sync_pdf.PdfDocument(inputBytes: bytes);
  try {
    final extractor = sync_pdf.PdfTextExtractor(document);

    for (int pageIndex = 0; pageIndex < document.pages.count; pageIndex++) {
      final pageSize = document.pages[pageIndex].size;
      final lines = extractor.extractTextLines(
        startPageIndex: pageIndex,
        endPageIndex: pageIndex,
      );

      for (final line in lines) {
        final text = line.text.trim();
        if (text.isEmpty) continue;
        blockCount++;
        sink.writeln(
          jsonEncode(<String, dynamic>{
            'text': text,
            'l': line.bounds.left,
            't': line.bounds.top,
            'r': line.bounds.right,
            'b': line.bounds.bottom,
            'page': pageIndex,
            'pw': pageSize.width,
            'ph': pageSize.height,
          }),
        );
      }
    }

    await sink.flush();
    return <String, dynamic>{
      'blockCount': blockCount,
    };
  } finally {
    document.dispose();
    await sink.close();
  }
}
