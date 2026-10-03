import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../data/models/inknote_model.dart';

/// Panoya yazılacak içerik: düz metin (her uygulamaya yapıştırılır) ve HTML
/// (renkli metin, kalın yazı ve checklist biçimini korur).
class CanvasClipboardPayload {
  const CanvasClipboardPayload({required this.plainText, required this.html});

  final String plainText;
  final String html;
}

/// Tuval blokları (metin kutuları, checklist'ler) için pano yazıcısı.
///
/// Flutter'ın `Clipboard` API'si yalnızca düz metin yazar. Android'de HTML
/// biçimini korumak için `MainActivity.kt` içindeki `inkflow/clipboard` kanalı
/// `ClipData.newHtmlText` ile yazar; diğer platformlarda düz metne düşer.
class CanvasClipboard {
  CanvasClipboard._();

  static const MethodChannel _channel = MethodChannel('inkflow/clipboard');

  /// Seçili blokları okuma sırasına göre (üstten alta, soldan sağa) düz metin
  /// ve HTML'e çevirir. [title] boş değilse en başa eklenir. Saf fonksiyon: pano
  /// erişimi yapmaz, bu yüzden doğrudan test edilebilir.
  static CanvasClipboardPayload buildPayload({
    String title = '',
    required List<TextData> texts,
    required List<ChecklistData> checklists,
  }) {
    final entries = <_ClipEntry>[
      for (final t in texts) _ClipEntry(y: t.y, x: t.x, text: t),
      for (final c in checklists) _ClipEntry(y: c.y, x: c.x, checklist: c),
    ]..sort((a, b) => a.y != b.y ? a.y.compareTo(b.y) : a.x.compareTo(b.x));

    final plainBlocks = <String>[];
    final htmlBlocks = <String>[];

    final trimmedTitle = title.trim();
    if (trimmedTitle.isNotEmpty) {
      plainBlocks.add(trimmedTitle);
      htmlBlocks.add('<h2>${_escape(trimmedTitle)}</h2>');
    }

    for (final entry in entries) {
      final text = entry.text;
      final checklist = entry.checklist;
      if (text != null) {
        if (text.text.trim().isEmpty) continue;
        plainBlocks.add(text.text);
        htmlBlocks.add(
          '<div>${richTextHtml(text.text, text.colorValue, text.colorRanges, bold: text.isBold)}</div>',
        );
      } else if (checklist != null) {
        final rows = checklist.rows
            .where((r) => r.text.trim().isNotEmpty)
            .toList();
        if (rows.isEmpty) continue;
        plainBlocks.add(
          rows.map((r) => '${r.checked ? '[x]' : '[ ]'} ${r.text}').join('\n'),
        );
        final items = rows.map((r) {
          final body = _escape(r.text);
          return r.checked
              ? '<li>☑ <s>$body</s></li>'
              : '<li>☐ $body</li>';
        });
        htmlBlocks.add(
          '<ul style="list-style-type:none;padding-left:0">${items.join()}</ul>',
        );
      }
    }

    return CanvasClipboardPayload(
      plainText: plainBlocks.join('\n\n'),
      html: htmlBlocks.join(),
    );
  }

  /// Metin düzenleyicide seçili bir aralığın (renk aralıklarıyla birlikte)
  /// panoya payload'ı. [ranges] seçimin başlangıcına göre kaydırılmış olmalıdır
  /// (bkz. [sliceRanges]).
  static CanvasClipboardPayload buildSelectionPayload({
    required String selectedText,
    required int colorValue,
    required List<TextColorRange> ranges,
  }) {
    return CanvasClipboardPayload(
      plainText: selectedText,
      html:
          '<div>${richTextHtml(selectedText, colorValue, ranges)}</div>',
    );
  }

  /// [start, end) aralığına düşen renk aralıklarını, aralığın başına göre
  /// kaydırılmış olarak döndürür.
  static List<TextColorRange> sliceRanges(
    List<TextColorRange> ranges,
    int start,
    int end,
  ) {
    final sliced = <TextColorRange>[];
    for (final r in ranges) {
      final s = r.start > start ? r.start : start;
      final e = r.end < end ? r.end : end;
      if (s >= e) continue;
      sliced.add(
        TextColorRange(start: s - start, end: e - start, colorValue: r.colorValue),
      );
    }
    return sliced;
  }

  /// Renk aralıklarını `<span>` parçalarına böler. Aralık dışındaki karakterler
  /// [colorValue] ile yazılır.
  static String richTextHtml(
    String text,
    int colorValue,
    List<TextColorRange> ranges, {
    bool bold = false,
  }) {
    final buffer = StringBuffer();
    var cursor = 0;
    final sorted = [...ranges]..sort((a, b) => a.start.compareTo(b.start));
    for (final r in sorted) {
      final start = r.start.clamp(cursor, text.length);
      final end = r.end.clamp(start, text.length);
      if (start > cursor) {
        buffer.write(_run(text.substring(cursor, start), colorValue, bold));
      }
      if (end > start) {
        buffer.write(_run(text.substring(start, end), r.colorValue, bold));
      }
      cursor = end;
    }
    if (cursor < text.length) {
      buffer.write(_run(text.substring(cursor), colorValue, bold));
    }
    return buffer.toString();
  }

  /// Payload'ı panoya yazar. Android'de HTML'li yazım dener; kanal yoksa ya da
  /// hata verirse ve diğer platformlarda düz metin yazılır.
  static Future<void> copyPayload(CanvasClipboardPayload payload) async {
    if (Platform.isAndroid) {
      try {
        await _channel.invokeMethod<void>('setRichText', {
          'text': payload.plainText,
          'html': payload.html,
        });
        return;
      } on PlatformException {
        // Aşağıdaki düz metin yedeğine düşer.
      } on MissingPluginException {
        // Aşağıdaki düz metin yedeğine düşer.
      }
    }
    await Clipboard.setData(ClipboardData(text: payload.plainText));
  }

  static String _run(String text, int colorValue, bool bold) {
    var body = _escape(text).replaceAll('\n', '<br>');
    if (bold) body = '<b>$body</b>';
    return '<span style="color:${_hexColor(colorValue)}">$body</span>';
  }

  static String _escape(String text) => const HtmlEscape().convert(text);

  /// ARGB değerinin RGB kısmını CSS rengine çevirir (saydamlık pano için
  /// önemsiz).
  static String _hexColor(int argb) =>
      '#${(argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
}

class _ClipEntry {
  const _ClipEntry({required this.y, required this.x, this.text, this.checklist});

  final double y;
  final double x;
  final TextData? text;
  final ChecklistData? checklist;
}
