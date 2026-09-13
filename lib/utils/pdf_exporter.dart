import 'package:flutter/material.dart' show Color, Colors, Offset;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'dart:typed_data';
import 'dart:io';
import 'package:share_plus/share_plus.dart';
import 'package:path_provider/path_provider.dart';
import '../../data/models/note_model.dart' as model;

class NoteExporter {
  static Future<void> exportNoteToPdf(model.Note note) async {
    final pdf = pw.Document();
    
    // A4 dimensions at 72 dpi: roughly 595 x 842
    // We used 800 x 1131 in Flutter. Scale factor:
    final scale = 595.0 / 800.0;

    // We have 5 A4 pages vertically
    for (int i = 0; i < 5; i++) {
      pdf.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          build: (pw.Context context) {
            final pageOffsetY = i * 842.0;

            return pw.FullPage(
              ignoreMargins: true,
              child: pw.ClipRect(
                child: pw.Transform.translate(
                  offset: PdfPoint(0, -pageOffsetY),
                  child: pw.Stack(
                    children: [
                      // Draw Strokes
                      pw.CustomPaint(
                        size: const PdfPoint(595, 842 * 5),
                        painter: (PdfGraphics canvas, PdfPoint size) {
                          for (final stroke in note.strokes) {
                            if (stroke.points.isEmpty) continue;

                            // Smart Color logic for PDF export (white background always)
                            PdfColor pdfColor = PdfColor.fromInt(stroke.colorValue);

                            // If highlighter, apply transparency
                            if (stroke.colorValue == const Color(0x80FFFF00).value) {
                               pdfColor = PdfColor.fromInt(Colors.yellow.value).withAlpha(0.5);
                            }

                            canvas.setFillColor(pdfColor);
                            
                            // Simple rendering of dots/lines
                            if (stroke.points.length == 1) {
                               final pt = stroke.points.first;
                               canvas.drawEllipse(pt.dx * scale, pt.dy * scale, stroke.size * scale, stroke.size * scale);
                               canvas.fillPath();
                            } else {
                              for (int j = 0; j < stroke.points.length - 1; j++) {
                                final pt1 = stroke.points[j];
                                final pt2 = stroke.points[j + 1];
                                
                                canvas.drawLine(
                                  pt1.dx * scale, 
                                  pt1.dy * scale, 
                                  pt2.dx * scale, 
                                  pt2.dy * scale
                                );
                              }
                              canvas.setLineWidth(stroke.size * scale);
                              canvas.setLineCap(PdfLineCap.round);
                              canvas.setLineJoin(PdfLineJoin.round);
                              canvas.setStrokeColor(pdfColor);
                              canvas.strokePath();
                            }
                          }
                        },
                      ),
                      
                      // Texts
                      ...note.texts.map((textData) {
                        return pw.Positioned(
                          left: textData.x * scale,
                          top: textData.y * scale,
                          child: pw.Container(
                            width: (800 - textData.x - 16 > 0 ? 800 - textData.x - 16 : 800) * scale,
                            child: pw.Text(
                              textData.text,
                              style: pw.TextStyle(
                                fontSize: textData.fontSize * scale,
                                fontWeight: textData.isBold ? pw.FontWeight.bold : pw.FontWeight.normal,
                                color: PdfColor.fromInt(textData.colorValue),
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      );
    }

    final bytes = await pdf.save();
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/${note.title.replaceAll(' ', '_')}.pdf');
    await file.writeAsBytes(bytes);
    
    // ignore: deprecated_member_use
    await Share.shareXFiles(
      [XFile(file.path)],
      subject: note.title,
    );
  }

  static Future<void> exportNoteToText(model.Note note) async {
    final buffer = StringBuffer();
    buffer.writeln(note.title);
    buffer.writeln('---');
    
    // Sort texts by Y to read top to bottom
    final sortedTexts = List<model.TextData>.from(note.texts)
      ..sort((a, b) {
        if ((a.y - b.y).abs() > 20) {
          return a.y.compareTo(b.y);
        }
        return a.x.compareTo(b.x);
      });
      
    for (final textData in sortedTexts) {
      if (textData.text.trim().isNotEmpty) {
        buffer.writeln(textData.text);
      }
    }
    
    await Share.share(
      buffer.toString(),
      subject: note.title,
    );
  }
}
