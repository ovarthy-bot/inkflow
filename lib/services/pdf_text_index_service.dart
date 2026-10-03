// ignore_for_file: avoid_print
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui';

import 'package:path_provider/path_provider.dart';
import 'package:pdfx/pdfx.dart' as pdfx;
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import '../data/models/ocr_text_block.dart';
import '../utils/windows_ocr_text_backend.dart';
import 'pdf_ocr/drive_ocr_cache_repository.dart';
import 'pdf_ocr/pdf_hash_service.dart';
import 'pdf_text_extract_worker.dart';

/// pdfium aynı anda iki `getPage`/`render` çağrısını kaldıramaz; UI
/// render'ı ile OCR render'ı kilitlenmesin diye tek kuyruk.
class PdfiumRenderGate {
  PdfiumRenderGate._();
  static final PdfiumRenderGate instance = PdfiumRenderGate._();

  Future<void> _chain = Future<void>.value();

  Future<T> run<T>(Future<T> Function() action) {
    final Future<void> previous = _chain;
    final Completer<void> gate = Completer<void>();
    _chain = gate.future;
    return () async {
      await previous;
      try {
        return await action();
      } finally {
        if (!gate.isCompleted) gate.complete();
      }
    }();
  }
}

/// Bir PDF dokümanı için tek seferlik metin/OCR çıkarımını yürütür ve
/// sonucu (sayfa başına metin + kaynak-uzayı bounding box) hem bellekte
/// hem diskte önbelleğe alır.
///
/// Mimari:
///   Doküman açılır → metin çıkarma ayrı isolate + zaman aşımı →
///   yetersiz/takılırsa görüntü OCR (canvas JPEG veya ayrı pdfx belgesi) →
///   cache → sonraki aramalar anında.
class PdfTextIndexService {
  PdfTextIndexService._();
  static final PdfTextIndexService instance = PdfTextIndexService._();

  final Map<String, List<OcrTextBlock>> _memoryCache = {};
  final Map<String, Future<List<OcrTextBlock>>> _inFlight = {};

  // İçe aktarım sırasında kullanıcı "OCR Taraması yapılsın mı?" sorusuna
  // "Hayır" derse bu path'ler için otomatik arka plan taraması atlanır.
  // Elle arama yapılırsa (aranacak metin bulunamazsa) bu bayrak yok sayılır.
  final Set<String> _autoOcrDisabledPaths = {};

  void disableAutoOcrFor(String pdfPath) {
    _autoOcrDisabledPaths.add(pdfPath);
  }

  bool isAutoOcrDisabled(String pdfPath) =>
      _autoOcrDisabledPaths.contains(pdfPath);

  // Ayarlanırsa (bkz. [configureDriveCache]) OCR/metin sonuçları içerik
  // hash'i üzerinden Drive'ın appDataFolder'ında da önbelleğe alınır; böylece
  // bir cihazda/platformda taranan bir PDF, aynı Google hesabıyla açılan
  // diğer cihaz/platformlarda yeniden taranmaz.
  DriveOcrCacheRepository? _driveCache;

  void configureDriveCache(DriveOcrCacheRepository repository) {
    _driveCache = repository;
  }

  void invalidate(String pdfPath) {
    _memoryCache.remove(pdfPath);
    _inFlight.remove(pdfPath);
  }

  bool hasMemoryIndex(String pdfPath) => _memoryCache.containsKey(pdfPath);

  Future<String> _cacheKeyFor(String pdfPath) async {
    final file = File(pdfPath);
    final stat = await file.stat();
    final safeName = pdfPath
        .replaceAll(RegExp(r'[^A-Za-z0-9]'), '_')
        .replaceAll(RegExp(r'_+'), '_');
    final key =
        '${safeName}_${stat.size}_${stat.modified.millisecondsSinceEpoch}';
    return 'v3_${key.hashCode.toUnsigned(32).toRadixString(16)}_${stat.size}';
  }

  Future<File> _diskCacheFile(String cacheKey) async {
    final dir = await getApplicationSupportDirectory();
    final cacheDir = Directory('${dir.path}/ocr_text_index');
    if (!await cacheDir.exists()) {
      await cacheDir.create(recursive: true);
    }
    return File('${cacheDir.path}/$cacheKey.json');
  }

  /// [pdfPath] için metin index'ini döndürür. Zaten kurulmuşsa yeniden
  /// OCR/extraction çalıştırmaz.
  ///
  /// [renderedPageImages] varsa (canvas'ta zaten çizilmiş JPEG'ler) OCR
  /// için pdfx belgesi yeniden açılmaz — pdfium kilitlenmesi önlenir.
  ///
  /// [onPhase] `'extracting' | 'ocr' | 'ready'`
  Future<List<OcrTextBlock>> getOrBuildIndex({
    required String pdfPath,
    required int pageCount,
    Map<int, Uint8List>? renderedPageImages,
    void Function(String phase)? onPhase,
    void Function(int page, int total)? onOcrProgress,
  }) async {
    final cached = _memoryCache[pdfPath];
    if (cached != null) {
      onPhase?.call('ready');
      return cached;
    }

    final existingFuture = _inFlight[pdfPath];
    if (existingFuture != null) {
      onPhase?.call('extracting');
      return existingFuture;
    }

    final future = _buildIndex(
      pdfPath: pdfPath,
      pageCount: pageCount,
      renderedPageImages: renderedPageImages,
      onPhase: onPhase,
      onOcrProgress: onOcrProgress,
    );
    _inFlight[pdfPath] = future;
    try {
      final result = await future;
      _memoryCache[pdfPath] = result;
      return result;
    } finally {
      _inFlight.remove(pdfPath);
    }
  }

  Future<List<OcrTextBlock>> _buildIndex({
    required String pdfPath,
    required int pageCount,
    Map<int, Uint8List>? renderedPageImages,
    void Function(String phase)? onPhase,
    void Function(int page, int total)? onOcrProgress,
  }) async {
    String? cacheKey;
    try {
      cacheKey = await _cacheKeyFor(pdfPath);
      final cacheFile = await _diskCacheFile(cacheKey);
      if (await cacheFile.exists()) {
        final raw = await cacheFile.readAsString();
        final List decoded = jsonDecode(raw) as List;
        final blocks = decoded
            .map((e) => OcrTextBlock.fromJson(e as Map<String, dynamic>))
            .toList();
        print(
            '[PdfTextIndex] Diskten yüklendi (${blocks.length} blok): $pdfPath');
        onPhase?.call('ready');
        return blocks;
      }
    } catch (e) {
      print('[PdfTextIndex] Disk cache okunamadı: $e');
    }

    String? contentHash;
    final driveCache = _driveCache;
    if (driveCache != null && pageCount > 0) {
      try {
        if (await driveCache.isAvailable) {
          contentHash = await PdfHashService.sha256File(pdfPath);
          onPhase?.call('driveCache');
          final downloaded = await driveCache
              .findAndDownload(contentHash, expectedPageCount: pageCount)
              .timeout(const Duration(seconds: 20), onTimeout: () => null);
          if (downloaded != null) {
            try {
              final raw = await downloaded.readAsString();
              final List decoded = jsonDecode(raw) as List;
              final blocks = decoded
                  .map((e) => OcrTextBlock.fromJson(e as Map<String, dynamic>))
                  .toList();
              print(
                  '[PdfTextIndex] Drive\'dan yüklendi (${blocks.length} blok): $pdfPath');
              onPhase?.call('ready');
              if (cacheKey != null) {
                try {
                  final localCacheFile = await _diskCacheFile(cacheKey);
                  await localCacheFile.writeAsString(raw);
                } catch (_) {
                  // Yerel yedekleme başarısız olsa da Drive'dan gelen sonuç
                  // geçerlidir; bir dahaki sefere tekrar Drive'a sorulur.
                }
              }
              return blocks;
            } catch (e) {
              print('[PdfTextIndex] Drive cache çözümlenemedi: $e');
            } finally {
              try {
                await downloaded.delete();
              } catch (_) {}
            }
          }
        }
      } catch (e) {
        print('[PdfTextIndex] Drive cache kontrolü başarısız: $e');
      }
    }

    onPhase?.call('extracting');

    Uint8List? pdfBytes;
    try {
      pdfBytes = await File(pdfPath).readAsBytes();
    } catch (e) {
      print('[PdfTextIndex] PDF okunamadı: $e');
    }

    List<OcrTextBlock> blocks = [];
    int totalTextLength = 0;
    bool extractOk = false;

    if (pdfBytes != null && pageCount > 0) {
      final extracted = await _extractTextInIsolate(pdfBytes, pageCount);
      if (extracted != null) {
        blocks = extracted.blocks;
        totalTextLength = extracted.totalLen;
        extractOk = true;
        print(
            '[PdfTextIndex] Isolate extract: ${blocks.length} blok, $totalTextLength karakter');
      } else {
        print('[PdfTextIndex] Metin çıkarma zaman aşımı/hata — görüntü OCR');
      }
    }

    // OCR'lı taranmış belgelerde text layer ya yoktur, ya da extract
    // takılır. Yetersiz metin veya başarısız extract → görüntü OCR.
    final bool needsOcr =
        !extractOk || totalTextLength < pageCount * 80 || blocks.isEmpty;

    if (needsOcr) {
      onPhase?.call('ocr');
      final ocrBlocks = await _ocrAllPages(
        pdfPath: pdfPath,
        pageCount: pageCount,
        renderedPageImages: renderedPageImages,
        onOcrProgress: onOcrProgress,
      );
      if (ocrBlocks.isNotEmpty) {
        blocks = ocrBlocks;
      }
    }

    onPhase?.call('ready');

    File? localCacheFile;
    if (cacheKey != null) {
      try {
        localCacheFile = await _diskCacheFile(cacheKey);
        final jsonStr = jsonEncode(blocks.map((b) => b.toJson()).toList());
        await localCacheFile.writeAsString(jsonStr);
      } catch (e) {
        print('[PdfTextIndex] Disk cache yazılamadı: $e');
        localCacheFile = null;
      }
    }

    // Drive'a yükleme best-effort ve arka plandadır — sonucu beklemeden
    // döneriz, ağ/auth sorunu OCR akışını asla yavaşlatmaz/başarısız kılmaz.
    if (driveCache != null && localCacheFile != null) {
      unawaited(_uploadToDriveCache(
        driveCache: driveCache,
        pdfPath: pdfPath,
        contentHash: contentHash,
        localCacheFile: localCacheFile,
        pageCount: pageCount,
        source: needsOcr ? 'ocr' : 'text',
      ));
    }

    return blocks;
  }

  Future<void> _uploadToDriveCache({
    required DriveOcrCacheRepository driveCache,
    required String pdfPath,
    required String? contentHash,
    required File localCacheFile,
    required int pageCount,
    required String source,
  }) async {
    try {
      if (!await driveCache.isAvailable) return;
      final hash = contentHash ?? await PdfHashService.sha256File(pdfPath);
      await driveCache.upload(
        pdfHash: hash,
        jsonlFile: localCacheFile,
        pageCount: pageCount,
        source: source,
      );
    } catch (e) {
      print('[PdfTextIndex] Drive cache yüklenemedi: $e');
    }
  }

  Future<({List<OcrTextBlock> blocks, int totalLen})?> _extractTextInIsolate(
    Uint8List bytes,
    int pageCount,
  ) async {
    final ReceivePort rp = ReceivePort();
    Isolate? isolate;
    Timer? killer;
    final completer = Completer<({List<OcrTextBlock> blocks, int totalLen})?>();
    final List<OcrTextBlock> blocks = [];
    int totalLen = 0;
    // 2 sayfa ~6sn. OCR'lı PDF asılı kalırsa görüntü OCR'a düşer.
    // Büyük belgeler için üst sınır 45sn — UI asla dakikalarca kilitlenmez.
    final Duration timeout = Duration(
      seconds: (4 + pageCount).clamp(4, 45),
    );

    void finish(({List<OcrTextBlock> blocks, int totalLen})? value) {
      if (!completer.isCompleted) completer.complete(value);
    }

    try {
      isolate = await Isolate.spawn(
        pdfTextExtractIsolateMain,
        <dynamic>[rp.sendPort, bytes, pageCount],
        errorsAreFatal: true,
        onError: rp.sendPort,
        onExit: rp.sendPort,
      );

      killer = Timer(timeout, () {
        print(
            '[PdfTextIndex] Extract isolate zaman aşımı (${timeout.inSeconds}s)');
        isolate?.kill(priority: Isolate.immediate);
        finish(null);
      });

      rp.listen((raw) {
        if (completer.isCompleted) return;
        if (raw is List) {
          print('[PdfTextIndex] Extract isolate hata: $raw');
          finish(null);
          return;
        }
        if (raw == null) {
          finish(blocks.isNotEmpty
              ? (blocks: blocks, totalLen: totalLen)
              : null);
          return;
        }
        if (raw is! Map) return;
        final map = Map<String, dynamic>.from(raw);
        switch (map['type']) {
          case 'page':
            totalLen += (map['len'] as num?)?.toInt() ?? 0;
            final list = map['blocks'];
            if (list is List) {
              for (final item in list) {
                if (item is Map) {
                  blocks.add(
                    OcrTextBlock.fromJson(Map<String, dynamic>.from(item)),
                  );
                }
              }
            }
            break;
          case 'done':
            totalLen = (map['totalLen'] as num?)?.toInt() ?? totalLen;
            finish((blocks: blocks, totalLen: totalLen));
            break;
          case 'error':
            print('[PdfTextIndex] Extract isolate hata: ${map['error']}');
            finish(null);
            break;
        }
      });

      return await completer.future;
    } catch (e) {
      print('[PdfTextIndex] Extract isolate spawn hata: $e');
      isolate?.kill(priority: Isolate.immediate);
      return null;
    } finally {
      killer?.cancel();
      rp.close();
      isolate?.kill(priority: Isolate.immediate);
    }
  }

  Future<List<OcrTextBlock>> _ocrAllPages({
    required String pdfPath,
    required int pageCount,
    Map<int, Uint8List>? renderedPageImages,
    void Function(int page, int total)? onOcrProgress,
  }) async {
    final List<OcrTextBlock> blocks = [];
    final tempDir = await getTemporaryDirectory();
    pdfx.PdfDocument? dedicatedDoc;

    try {
      for (int i = 0; i < pageCount; i++) {
        onOcrProgress?.call(i, pageCount);

        Uint8List? jpeg = renderedPageImages?[i];
        double? pageWidthPts;
        double? pageHeightPts;

        if (jpeg == null) {
          dedicatedDoc ??= await PdfiumRenderGate.instance.run(
            () => pdfx.PdfDocument.openFile(pdfPath),
          );
          final rendered = await _renderPageJpeg(dedicatedDoc!, i);
          if (rendered == null) continue;
          jpeg = rendered.bytes;
          pageWidthPts = rendered.pageWidth;
          pageHeightPts = rendered.pageHeight;
        }

        final tempFile = File(
          '${tempDir.path}/ocr_idx_${DateTime.now().microsecondsSinceEpoch}_$i.jpg',
        );
        try {
          await tempFile.writeAsBytes(jpeg, flush: true);
          final pageBlocks = await _ocrImageFile(
            path: tempFile.path,
            jpegBytes: jpeg,
            pageIndex: i,
            pageWidthPts: pageWidthPts,
            pageHeightPts: pageHeightPts,
          );
          blocks.addAll(pageBlocks);
        } catch (e) {
          print('[PdfTextIndex] Sayfa $i OCR hatası: $e');
        } finally {
          try {
            if (await tempFile.exists()) await tempFile.delete();
          } catch (_) {}
        }
      }
    } catch (e) {
      print('[PdfTextIndex] OCR döngüsü hatası: $e');
    } finally {
      if (dedicatedDoc != null) {
        try {
          await dedicatedDoc.close();
        } catch (_) {}
      }
    }

    return blocks;
  }

  Future<({Uint8List bytes, double pageWidth, double pageHeight})?>
      _renderPageJpeg(pdfx.PdfDocument doc, int pageIndex) async {
    return PdfiumRenderGate.instance.run(() async {
      final page = await doc.getPage(pageIndex + 1);
      try {
        final double pageWidthPoints = page.width;
        final double pageHeightPoints = page.height;
        final pageImage = await page.render(
          width: pageWidthPoints * 2.0,
          height: pageHeightPoints * 2.0,
          format: pdfx.PdfPageImageFormat.jpeg,
        );
        if (pageImage == null) return null;
        return (
          bytes: pageImage.bytes,
          pageWidth: pageWidthPoints,
          pageHeight: pageHeightPoints,
        );
      } finally {
        await page.close();
      }
    });
  }

  Future<List<OcrTextBlock>> _ocrImageFile({
    required String path,
    required Uint8List jpegBytes,
    required int pageIndex,
    double? pageWidthPts,
    double? pageHeightPts,
  }) async {
    final dims = _jpegDimensions(jpegBytes);
    final double imgW = (dims?.w ?? 0).toDouble();
    final double imgH = (dims?.h ?? 0).toDouble();

    // Canvas'tan gelen görseller PDF point uzayı değil, 800×1131 canvas
    // uzayına BoxFit.fill ile gerilir. OCR kutusunu canvas'a map'lemek
    // için pageWidth/Height olarak canvas boyutunu kullanırız.
    final bool fromCanvasSnapshot =
        pageWidthPts == null || pageHeightPts == null;
    final double srcW = fromCanvasSnapshot ? 800.0 : pageWidthPts;
    final double srcH = fromCanvasSnapshot ? 1131.0 : pageHeightPts;

    if (Platform.isAndroid || Platform.isIOS) {
      final textRecognizer =
          TextRecognizer(script: TextRecognitionScript.latin);
      try {
        final inputImage = InputImage.fromFilePath(path);
        final recognizedText = await textRecognizer.processImage(inputImage);
        if (imgW <= 0 || imgH <= 0) return const [];
        final double scaleX = srcW / imgW;
        final double scaleY = srcH / imgH;
        final List<OcrTextBlock> out = [];
        for (final block in recognizedText.blocks) {
          for (final line in block.lines) {
            if (line.text.trim().isEmpty) continue;
            final b = line.boundingBox;
            out.add(OcrTextBlock(
              text: line.text,
              bounds: Rect.fromLTRB(
                b.left * scaleX,
                b.top * scaleY,
                b.right * scaleX,
                b.bottom * scaleY,
              ),
              pageIndex: pageIndex,
              pageWidth: srcW,
              pageHeight: srcH,
            ));
          }
        }
        return out;
      } finally {
        await textRecognizer.close();
      }
    }

    if (Platform.isWindows) {
      final ocrResult = await WindowsOcrTextBackend.recognizeImageFile(path);
      final double ocrW =
          ocrResult.imageWidth > 0 ? ocrResult.imageWidth : imgW;
      final double ocrH =
          ocrResult.imageHeight > 0 ? ocrResult.imageHeight : imgH;
      if (ocrResult.lines.isEmpty || ocrW <= 0 || ocrH <= 0) {
        return const [];
      }
      final double scaleX = srcW / ocrW;
      final double scaleY = srcH / ocrH;
      return [
        for (final line in ocrResult.lines)
          if (line.text.trim().isNotEmpty)
            OcrTextBlock(
              text: line.text,
              bounds: Rect.fromLTWH(
                line.left * scaleX,
                line.top * scaleY,
                line.width * scaleX,
                line.height * scaleY,
              ),
              pageIndex: pageIndex,
              pageWidth: srcW,
              pageHeight: srcH,
            ),
      ];
    }

    return const [];
  }
}

({int w, int h})? _jpegDimensions(Uint8List bytes) {
  if (bytes.length < 4 || bytes[0] != 0xFF || bytes[1] != 0xD8) return null;
  int i = 2;
  while (i + 8 < bytes.length) {
    if (bytes[i] != 0xFF) {
      i++;
      continue;
    }
    final int marker = bytes[i + 1];
    if (marker == 0xC0 || marker == 0xC1 || marker == 0xC2) {
      final int h = (bytes[i + 5] << 8) | bytes[i + 6];
      final int w = (bytes[i + 7] << 8) | bytes[i + 8];
      if (w > 0 && h > 0) return (w: w, h: h);
      return null;
    }
    if (marker == 0xD8 ||
        marker == 0xD9 ||
        marker == 0x01 ||
        (marker >= 0xD0 && marker <= 0xD7)) {
      i += 2;
      continue;
    }
    if (i + 3 >= bytes.length) break;
    final int len = (bytes[i + 2] << 8) | bytes[i + 3];
    if (len < 2) break;
    i += 2 + len;
  }
  return null;
}
