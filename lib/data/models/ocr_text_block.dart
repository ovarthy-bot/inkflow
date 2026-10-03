import 'dart:ui';

/// Platformdan bağımsız, tek bir OCR/metin-çıkarma sonucu.
///
/// [bounds], [pageWidth] x [pageHeight] boyutundaki KAYNAK sayfa uzayında
/// (PDF point uzayı) ifade edilir. Ekranda gösterilecek highlight dikdörtgeni
/// bu kaynak uzaydan canvas uzayına (paperWidth x pageHeightPx) açıkça
/// ölçeklenerek elde edilir — sabit katsayı kullanılmaz.
class OcrTextBlock {
  final String text;
  final Rect bounds;
  final int pageIndex;
  final double pageWidth;
  final double pageHeight;

  const OcrTextBlock({
    required this.text,
    required this.bounds,
    required this.pageIndex,
    required this.pageWidth,
    required this.pageHeight,
  });

  Map<String, dynamic> toJson() => {
        'text': text,
        'l': bounds.left,
        't': bounds.top,
        'r': bounds.right,
        'b': bounds.bottom,
        'page': pageIndex,
        'pw': pageWidth,
        'ph': pageHeight,
      };

  factory OcrTextBlock.fromJson(Map<String, dynamic> json) => OcrTextBlock(
        text: json['text'] as String,
        bounds: Rect.fromLTRB(
          (json['l'] as num).toDouble(),
          (json['t'] as num).toDouble(),
          (json['r'] as num).toDouble(),
          (json['b'] as num).toDouble(),
        ),
        pageIndex: json['page'] as int,
        pageWidth: (json['pw'] as num).toDouble(),
        pageHeight: (json['ph'] as num).toDouble(),
      );

  /// Bu bloğun kaynak (PDF point) uzayındaki dikdörtgenini, hedef canvas
  /// uzayına (ör. paperWidth x pageHeightPx) matematiksel olarak eşler.
  /// Sabit/magic katsayı kullanılmaz; ölçek kaynak/hedef oranından hesaplanır.
  Rect toCanvasRect(double canvasPageWidth, double canvasPageHeight) {
    if (pageWidth <= 0 || pageHeight <= 0) return bounds;
    final double scaleX = canvasPageWidth / pageWidth;
    final double scaleY = canvasPageHeight / pageHeight;
    return Rect.fromLTWH(
      bounds.left * scaleX,
      bounds.top * scaleY,
      bounds.width * scaleX,
      bounds.height * scaleY,
    );
  }
}
