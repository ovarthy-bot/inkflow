import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'dart:io';
import 'package:share_plus/share_plus.dart';
import 'package:path_provider/path_provider.dart';
import '../data/models/inknote_model.dart' as model;
import 'package:pdfx/pdfx.dart' as pdfx;
import 'latex_image_renderer.dart';

/// Checklist satır yüksekliği — canvas_widget.dart'taki
/// `_kChecklistRowHeight` ile aynı olmalı (header kaldırıldığı için 0 kabul
/// edilir), aksi halde dışa aktarılan satırlar ekrandakiyle örtüşmez.
const double _kExportChecklistRowHeight = 56.0;

class InknoteModelPdfExporter {
  static Future<void> showExportDialog(
    BuildContext context,
    model.InknoteModel note,
  ) async {
    bool showPageNumbers = true;

    final bool? shouldExport = await showDialog<bool>(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setState) {
            return AlertDialog(
              title: const Text('PDF Olarak Dışa Aktar'),
              // Row + Spacer, metnin sığmadığı dar ekranlarda içeriğin sağa
              // taşmasına yol açıyordu. SwitchListTile metni sarar ve anahtarı
              // her zaman pencerenin içinde tutar.
              content: SizedBox(
                width: 320,
                child: SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Sayfa numaraları PDF\'te görünsün mü?'),
                  value: showPageNumbers,
                  onChanged: (val) => setState(() => showPageNumbers = val),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('İptal'),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text(
                    'Oluştur',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            );
          },
        );
      },
    );

    if (shouldExport == true) {
      if (!context.mounted) return;
      await exportNoteToPdf(
        context,
        note,
        showPageNumbers: showPageNumbers,
      );
    }
  }

  /// `pw` paketinin varsayılan fontu Helvetica'dır (WinAnsi kodlaması) ve
  /// ş, ğ, ı, İ gibi Türkçe harfleri içermez; bunlar kutu olarak çıkıyordu.
  /// Bu yüzden uygulamaya gömülü Carlito (Calibri ile metrik uyumlu, Türkçe
  /// karakterleri içeren) fontu dokümanın temasına bağlanır.
  static Future<pw.ThemeData> _buildPdfTheme() async {
    final regular = pw.Font.ttf(
      await rootBundle.load('assets/fonts/Carlito-Regular.ttf'),
    );
    final bold = pw.Font.ttf(
      await rootBundle.load('assets/fonts/Carlito-Bold.ttf'),
    );
    return pw.ThemeData.withFont(base: regular, bold: bold);
  }

  static Future<Uint8List> generatePdfBytes(
    BuildContext context,
    model.InknoteModel note, {
    bool showPageNumbers = true,
  }) async {
    final pdf = pw.Document(theme: await _buildPdfTheme());

    // A4 dimensions at 72 dpi: roughly 595 x 842
    // We used 800 x 1131 in Flutter. Scale factor:
    final scale = 595.0 / 800.0;

    int pageCount = note.pageCount;
    List<pw.Image> bgImages = [];

    if (note.pdfPath != null) {
      try {
        final pdfDoc = await pdfx.PdfDocument.openFile(note.pdfPath!);
        pageCount = pdfDoc.pagesCount;

        for (int i = 1; i <= pageCount; i++) {
          final page = await pdfDoc.getPage(i);
          // Render to 2x resolution for better quality
          final pageImage = await page.render(
            width: page.width * 2,
            height: page.height * 2,
            format: pdfx.PdfPageImageFormat.jpeg,
          );
          if (pageImage != null) {
            bgImages.add(pw.Image(pw.MemoryImage(pageImage.bytes)));
          }
          await page.close();
        }
      } catch (e) {
        print("Error rendering PDF background: $e");
      }
    }

    // LaTeX blocks render a live widget tree off-screen (see
    // latex_image_renderer.dart), so every block must be rasterized up
    // front — the `pw.Page.build` callback below is synchronous and runs
    // per-page, long after this await would need to resolve.
    final Map<String, pw.MemoryImage> latexImages = {};
    if (context.mounted) {
      for (final eq in note.latexEquations) {
        if (!context.mounted) break;
        final bytes = await renderLatexToPngBytes(
          context,
          eq,
          pixelRatio: 3.0,
        );
        if (bytes != null) {
          latexImages[eq.id] = pw.MemoryImage(bytes);
        }
      }
    }

    // We have either 5 empty A4 pages or the PDF's pages
    for (int i = 0; i < pageCount; i++) {
      pdf.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          build: (pw.Context context) {
            final pageOffsetY = i * 842.0;

            return pw.FullPage(
              ignoreMargins: true,
              child: pw.Stack(
                children: [
                  // Draw Background PDF Page
                  if (bgImages.isNotEmpty && i < bgImages.length)
                    pw.Positioned.fill(child: bgImages[i]),

                  // Draw Strokes, Images, and Texts on top
                  pw.Positioned.fill(
                    child: pw.ClipRect(
                      child: pw.Stack(
                        children: [
                          // Images
                          ...note.images
                              .where((img) => File(img.path).existsSync())
                              .map((img) {
                                final localY = (img.y * scale) - pageOffsetY;
                                final imgBytes = File(
                                  img.path,
                                ).readAsBytesSync();
                                return pw.Positioned(
                                  left: img.x * scale,
                                  top: localY,
                                  child: pw.Transform.rotate(
                                    angle: -img
                                        .rotation, // pdf package uses counter-clockwise
                                    child: pw.Container(
                                      width: img.width * scale,
                                      height: img.height * scale,
                                      child: pw.Image(
                                        pw.MemoryImage(imgBytes),
                                        fit: pw.BoxFit.fill,
                                      ),
                                    ),
                                  ),
                                );
                              }),

                          // LaTeX equations (pre-rasterized above)
                          ...note.latexEquations
                              .where((eq) => latexImages.containsKey(eq.id))
                              .map((eq) {
                                final localY = (eq.y * scale) - pageOffsetY;
                                return pw.Positioned(
                                  left: eq.x * scale,
                                  top: localY,
                                  child: pw.Transform.rotate(
                                    angle: -eq.rotation,
                                    child: pw.SizedBox(
                                      width: eq.width * scale,
                                      height: eq.height * scale,
                                      child: pw.Image(
                                        latexImages[eq.id]!,
                                        fit: pw.BoxFit.contain,
                                      ),
                                    ),
                                  ),
                                );
                              }),

                          // Draw Strokes — opaque strokes first, then transparent
                          pw.CustomPaint(
                            size: const PdfPoint(595, 842),
                            painter: (PdfGraphics canvas, PdfPoint size) {
                              // Draw opaque strokes first (normal pen)
                              _drawStrokes(
                                canvas: canvas,
                                strokes: note.strokes,
                                pageOffsetY: pageOffsetY,
                                scale: scale,
                                opaqueOnly: true,
                              );
                            },
                          ),

                          // Transparent strokes (highlighter) drawn separately
                          // so they composite correctly over the background
                          pw.CustomPaint(
                            size: const PdfPoint(595, 842),
                            painter: (PdfGraphics canvas, PdfPoint size) {
                              _drawStrokes(
                                canvas: canvas,
                                strokes: note.strokes,
                                pageOffsetY: pageOffsetY,
                                scale: scale,
                                opaqueOnly: false,
                              );
                            },
                          ),

                          // Texts
                          ...note.texts.map((textData) {
                            final localY = (textData.y * scale) - pageOffsetY;
                            return pw.Positioned(
                              left: textData.x * scale,
                              top: localY,
                              child: pw.Container(
                                width:
                                    (textData.width > 0
                                        ? textData.width
                                        : 800 - textData.x - 16) *
                                    scale,
                                child: pw.Text(
                                  textData.text,
                                  style: pw.TextStyle(
                                    fontSize: textData.fontSize,
                                    fontWeight: textData.isBold
                                        ? pw.FontWeight.bold
                                        : pw.FontWeight.normal,
                                    fontStyle: textData.isItalic
                                        ? pw.FontStyle.italic
                                        : pw.FontStyle.normal,
                                    color: PdfColor.fromInt(
                                      textData.colorValue,
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }),

                          // Yapılacaklar listeleri (checklists)
                          ...note.checklists.expand((c) {
                            final blockTop = (c.y * scale) - pageOffsetY;
                            return c.rows.asMap().entries.map((entry) {
                              final row = entry.value;
                              final rowTop =
                                  blockTop +
                                  entry.key *
                                      _kExportChecklistRowHeight *
                                      scale;
                              return pw.Positioned(
                                left: c.x * scale,
                                top: rowTop,
                                child: pw.SizedBox(
                                  width: c.width * scale,
                                  height: _kExportChecklistRowHeight * scale,
                                  child: pw.Row(
                                    crossAxisAlignment:
                                        pw.CrossAxisAlignment.center,
                                    children: [
                                      if (c.isBulletList)
                                        pw.Container(
                                          width: 6,
                                          height: 6,
                                          margin: const pw.EdgeInsets.only(
                                            left: 4,
                                            right: 14,
                                          ),
                                          decoration: const pw.BoxDecoration(
                                            shape: pw.BoxShape.circle,
                                            color: PdfColors.black,
                                          ),
                                        )
                                      else
                                        pw.Container(
                                          width: 14,
                                          height: 14,
                                          margin: const pw.EdgeInsets.only(
                                            right: 10,
                                          ),
                                          decoration: pw.BoxDecoration(
                                            border: pw.Border.all(
                                              color: PdfColors.black,
                                              width: 1,
                                            ),
                                            color: row.checked
                                                ? PdfColors.black
                                                : null,
                                          ),
                                        ),
                                      pw.Expanded(
                                        child: pw.Text(
                                          row.text,
                                          style: pw.TextStyle(
                                            fontSize: 12.0,
                                            decoration:
                                                !c.isBulletList && row.checked
                                                ? pw.TextDecoration.lineThrough
                                                : pw.TextDecoration.none,
                                            color:
                                                !c.isBulletList && row.checked
                                                ? PdfColors.grey600
                                                : PdfColors.black,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            });
                          }),

                          // Sayfa numarası. (Eskiden koşul her zaman false
                          // olduğu için hiç çizilmiyordu.) pdf paketi metin
                          // renginin alfa değerini uygulamadığından saydamlık
                          // pw.Opacity ile verilir.
                          if (showPageNumbers)
                            pw.Positioned(
                              bottom: 20,
                              right: 30,
                              child: pw.Opacity(
                                opacity: 0.35,
                                child: pw.Text(
                                  'Sayfa ${i + 1}',
                                  style: pw.TextStyle(
                                    fontSize: 48 * scale,
                                    fontWeight: pw.FontWeight.bold,
                                    color: PdfColors.grey700,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      );
    }

    return await pdf.save();
  }

  static Future<void> exportNoteToPdf(
    BuildContext context,
    model.InknoteModel note, {
    bool showPageNumbers = true,
  }) async {
    final bytes = await generatePdfBytes(
      context,
      note,
      showPageNumbers: showPageNumbers,
    );
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/${note.title.replaceAll(' ', '_')}.pdf');
    await file.writeAsBytes(bytes);

    if (Platform.isAndroid || Platform.isIOS || Platform.isWindows) {
      await Share.shareXFiles([
        XFile(file.path),
      ], text: 'Check out this note: ${note.title}');
    }
  }

  /// Draws strokes onto the PDF canvas.
  /// [opaqueOnly] = true → draws only fully opaque strokes (normal pen)
  /// [opaqueOnly] = false → draws only semi-transparent strokes (highlighter)
  static void _drawStrokes({
    required PdfGraphics canvas,
    required List<model.Stroke> strokes,
    required double pageOffsetY,
    required double scale,
    required bool opaqueOnly,
  }) {
    for (final stroke in strokes) {
      if (stroke.points.isEmpty) continue;
      if (stroke.color == '#00000000') continue;

      Color strokeFlutterColor = Colors.black;
      if (stroke.color.startsWith('#')) {
        final hex = stroke.color.substring(1);
        strokeFlutterColor = Color(int.parse(hex, radix: 16));
      }
      final isTransparent = (strokeFlutterColor.a * 255.0).round() < 255;

      // Filter by opacity type
      if (opaqueOnly && isTransparent) continue;
      if (!opaqueOnly && !isTransparent) continue;

      // Build the pure RGB PdfColor (no alpha — we handle it via graphic state)
      // Flutter 3.22+ Color.r/.g/.b already return 0.0–1.0; do NOT divide by 255
      final pdfColor = PdfColor(
        strokeFlutterColor.r,
        strokeFlutterColor.g,
        strokeFlutterColor.b,
      );

      if (isTransparent) {
        // Use PDF graphic state for transparency (proper alpha in PDF)
        final opacity = strokeFlutterColor.a;
        canvas.setGraphicState(
          PdfGraphicState(opacity: opacity, strokeOpacity: opacity),
        );
      }

      canvas.setFillColor(pdfColor);
      canvas.setStrokeColor(pdfColor);

      if (stroke.points.length == 1) {
        final pt = stroke.points.first;
        final localY = (pt.y * scale) - pageOffsetY;
        final radius = stroke.strokeWidth * scale * 0.5;
        canvas.drawEllipse(pt.x * scale, 842.0 - localY, radius, radius);
        canvas.fillPath();
      } else {
        // Draw as thick rounded line segments using filled ellipses
        // This mimics perfect_freehand's output better than strokePath
        canvas.setLineWidth(stroke.strokeWidth * scale);
        canvas.setLineCap(PdfLineCap.round);
        canvas.setLineJoin(PdfLineJoin.round);

        bool first = true;
        for (final pt in stroke.points) {
          final px = pt.x * scale;
          final py = 842.0 - ((pt.y * scale) - pageOffsetY);
          if (first) {
            canvas.moveTo(px, py);
            first = false;
          } else {
            canvas.lineTo(px, py);
          }
        }
        canvas.strokePath();
      }

      if (isTransparent) {
        // Reset graphic state back to fully opaque
        canvas.setGraphicState(
          const PdfGraphicState(opacity: 1.0, strokeOpacity: 1.0),
        );
      }
    }
  }

  static Future<void> exportNoteToText(model.InknoteModel note) async {
    final buffer = StringBuffer();
    buffer.writeln(note.title);
    buffer.writeln('---');

    // Metin kutuları ve yapılacaklar listesi satırlarını tek bir listede
    // birleştirip Y konumuna göre sıralıyoruz ki sayfadaki okuma sırası
    // korunsun (checklist'ler aksi halde dışa aktarılan metinde hiç yer
    // almıyordu).
    final entries = <({double y, double x, String text})>[
      ...note.texts.map((t) => (y: t.y, x: t.x, text: t.text)),
      ...note.checklists.expand(
        (c) => c.rows.asMap().entries.map(
          (entry) => (
            y: c.y + entry.key * _kExportChecklistRowHeight,
            x: c.x,
            text: '${entry.value.checked ? '[x]' : '[ ]'} ${entry.value.text}',
          ),
        ),
      ),
    ]..sort((a, b) {
      if ((a.y - b.y).abs() > 20) {
        return a.y.compareTo(b.y);
      }
      return a.x.compareTo(b.x);
    });

    for (final entry in entries) {
      if (entry.text.trim().isNotEmpty) {
        buffer.writeln(entry.text);
      }
    }

    await Share.share(buffer.toString(), subject: note.title);
  }

  static Future<void> exportNoteToImage(
    BuildContext context,
    model.InknoteModel note,
  ) async {
    final bytes = await generatePdfBytes(context, note, showPageNumbers: false);
    final pdfDoc = await pdfx.PdfDocument.openData(bytes);
    final pageCount = pdfDoc.pagesCount;
    
    final dir = await getTemporaryDirectory();
    final List<XFile> files = [];

    for (int i = 1; i <= pageCount; i++) {
      final page = await pdfDoc.getPage(i);
      final pageImage = await page.render(
        width: page.width * 2, // High resolution
        height: page.height * 2,
        format: pdfx.PdfPageImageFormat.jpeg,
      );
      if (pageImage != null) {
        final fileName = '${note.title.replaceAll(' ', '_')}_sayfa_$i.jpg';
        final file = File('${dir.path}/$fileName');
        await file.writeAsBytes(pageImage.bytes);
        files.add(XFile(file.path));
      }
      await page.close();
    }
    
    if (files.isNotEmpty && (Platform.isAndroid || Platform.isIOS || Platform.isWindows)) {
      await Share.shareXFiles(files, text: 'Check out this note: ${note.title}');
    }
  }
}

