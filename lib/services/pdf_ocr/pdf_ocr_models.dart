
import '../../data/models/ocr_text_block.dart';

enum PdfOcrPhase {
  hashing,
  localCache,
  driveCache,
  textLayerCheck,
  /// PDF'in mevcut text layer'ı okunuyor (Syncfusion PdfTextExtractor).
  textReading,
  rendering,
  ocr,
  writing,
  /// Index hazır; şimdi normalize-edilmiş string araması yapılıyor.
  searching,
  ready,
  error,
}

class PdfOcrProgress {
  final PdfOcrPhase phase;
  final int completedPages;
  final int totalPages;
  final String message;
  final String? pdfHash;

  const PdfOcrProgress({
    required this.phase,
    this.completedPages = 0,
    this.totalPages = 0,
    this.message = '',
    this.pdfHash,
  });

  double? get fraction {
    if (totalPages <= 0) return null;
    return (completedPages / totalPages).clamp(0.0, 1.0);
  }

  int get percent => ((fraction ?? 0.0) * 100).round();

  bool get isOcr => phase == PdfOcrPhase.ocr;
  bool get isBusy =>
      phase == PdfOcrPhase.hashing ||
      phase == PdfOcrPhase.localCache ||
      phase == PdfOcrPhase.driveCache ||
      phase == PdfOcrPhase.textLayerCheck ||
      phase == PdfOcrPhase.textReading ||
      phase == PdfOcrPhase.rendering ||
      phase == PdfOcrPhase.ocr ||
      phase == PdfOcrPhase.writing ||
      phase == PdfOcrPhase.searching;
}

class PdfIndexManifest {
  final int schemaVersion;
  final String pdfHash;
  final String source; // text | ocr | drive
  final int pageCount;
  final int chunkSize;
  final int chunkCount;
  final DateTime createdAt;

  const PdfIndexManifest({
    required this.schemaVersion,
    required this.pdfHash,
    required this.source,
    required this.pageCount,
    required this.chunkSize,
    required this.chunkCount,
    required this.createdAt,
  });

  Map<String, dynamic> toJson() => {
        'schemaVersion': schemaVersion,
        'pdfHash': pdfHash,
        'source': source,
        'pageCount': pageCount,
        'chunkSize': chunkSize,
        'chunkCount': chunkCount,
        'createdAt': createdAt.toIso8601String(),
      };

  factory PdfIndexManifest.fromJson(Map<String, dynamic> json) {
    return PdfIndexManifest(
      schemaVersion: (json['schemaVersion'] as num?)?.toInt() ?? 1,
      pdfHash: json['pdfHash'] as String,
      source: json['source'] as String? ?? 'ocr',
      pageCount: (json['pageCount'] as num?)?.toInt() ?? 0,
      chunkSize: (json['chunkSize'] as num?)?.toInt() ?? 10,
      chunkCount: (json['chunkCount'] as num?)?.toInt() ?? 0,
      createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    );
  }
}

class OcrPageResult {
  final int imageWidth;
  final int imageHeight;
  final List<OcrTextBlock> blocks;
  final String? error;

  const OcrPageResult({
    required this.imageWidth,
    required this.imageHeight,
    required this.blocks,
    this.error,
  });

  bool get hasError => error != null && error!.isNotEmpty;
}
