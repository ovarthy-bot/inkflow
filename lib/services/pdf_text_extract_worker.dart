import 'dart:isolate';
import 'dart:typed_data';

import 'package:syncfusion_flutter_pdf/pdf.dart' as sync_pdf;

/// Flutter eklentisi (pdfx / ML Kit) yüklemeyen sade isolate giriş noktası.
/// [args] = `[SendPort replyPort, Uint8List pdfBytes, int pageCount]`
void pdfTextExtractIsolateMain(List<dynamic> args) {
  final SendPort replyPort = args[0] as SendPort;
  final Uint8List bytes = args[1] as Uint8List;
  final int pageCount = args[2] as int;
  try {
    final sync_pdf.PdfDocument doc = sync_pdf.PdfDocument(inputBytes: bytes);
    try {
      final extractor = sync_pdf.PdfTextExtractor(doc);
      int totalLen = 0;
      for (int i = 0; i < pageCount; i++) {
        final lines = extractor.extractTextLines(
          startPageIndex: i,
          endPageIndex: i,
        );
        final pageSize = doc.pages[i].size;
        final List<Map<String, dynamic>> pageBlocks = <Map<String, dynamic>>[];
        int pageLen = 0;
        for (final line in lines) {
          final String text = line.text;
          if (text.trim().isEmpty) continue;
          pageLen += text.length;
          pageBlocks.add(<String, dynamic>{
            'text': text,
            'l': line.bounds.left,
            't': line.bounds.top,
            'r': line.bounds.right,
            'b': line.bounds.bottom,
            'page': i,
            'pw': pageSize.width,
            'ph': pageSize.height,
          });
        }
        totalLen += pageLen;
        replyPort.send(<String, dynamic>{
          'type': 'page',
          'index': i,
          'len': pageLen,
          'blocks': pageBlocks,
        });
      }
      replyPort.send(<String, dynamic>{
        'type': 'done',
        'totalLen': totalLen,
      });
    } finally {
      doc.dispose();
    }
  } catch (e) {
    replyPort.send(<String, dynamic>{
      'type': 'error',
      'error': e.toString(),
    });
  }
}
