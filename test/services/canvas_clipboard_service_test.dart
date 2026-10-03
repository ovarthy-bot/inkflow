import 'package:flutter_test/flutter_test.dart';
import 'package:inkflow/data/models/inknote_model.dart';
import 'package:inkflow/services/canvas_clipboard_service.dart';

void main() {
  TextData buildText({
    String id = 't1',
    required String text,
    double y = 100,
    double x = 24,
    bool isBold = false,
  }) {
    return TextData(
      id: id,
      text: text,
      x: x,
      y: y,
      colorValue: 0xFF000000,
      fontSize: 12,
      isBold: isBold,
    );
  }

  group('buildPayload plain text', () {
    test('writes title, checklist and text blocks in reading order', () {
      final text = buildText(text: 'Merhaba Dünya', y: 100);
      final checklist = ChecklistData(
        id: 'c1',
        x: 24,
        y: 50,
        rows: [
          ChecklistRow(id: 'r1', text: 'Süt al'),
          ChecklistRow(id: 'r2', text: 'Ekmek', checked: true),
        ],
      );

      final payload = CanvasClipboard.buildPayload(
        title: 'Alışveriş',
        texts: [text],
        checklists: [checklist],
      );

      expect(
        payload.plainText,
        'Alışveriş\n\n[ ] Süt al\n[x] Ekmek\n\nMerhaba Dünya',
      );
    });

    test('omits an empty title and blank text blocks', () {
      final payload = CanvasClipboard.buildPayload(
        title: '   ',
        texts: [buildText(text: '   ')],
        checklists: const [],
      );
      expect(payload.plainText, isEmpty);
      expect(payload.html, isEmpty);
    });

    test('skips checklist rows with no text', () {
      final checklist = ChecklistData(
        id: 'c1',
        x: 24,
        y: 50,
        rows: [
          ChecklistRow(id: 'r1', text: '  '),
          ChecklistRow(id: 'r2', text: 'Kahve'),
        ],
      );
      final payload = CanvasClipboard.buildPayload(
        texts: const [],
        checklists: [checklist],
      );
      expect(payload.plainText, '[ ] Kahve');
    });
  });

  group('buildPayload html', () {
    test('keeps colored ranges as spans', () {
      final text = buildText(text: 'Merhaba Dünya');
      text.setColorForRange(8, 13, 0xFFFF0000);

      final payload = CanvasClipboard.buildPayload(
        texts: [text],
        checklists: const [],
      );

      expect(
        payload.html,
        '<div><span style="color:#000000">Merhaba </span>'
        '<span style="color:#ff0000">Dünya</span></div>',
      );
    });

    test('renders title as heading and checklist as list with boxes', () {
      final checklist = ChecklistData(
        id: 'c1',
        x: 24,
        y: 50,
        rows: [
          ChecklistRow(id: 'r1', text: 'Süt al'),
          ChecklistRow(id: 'r2', text: 'Ekmek', checked: true),
        ],
      );
      final payload = CanvasClipboard.buildPayload(
        title: 'Alışveriş',
        texts: const [],
        checklists: [checklist],
      );

      expect(payload.html, contains('<h2>Alışveriş</h2>'));
      expect(payload.html, contains('<li>☐ Süt al</li>'));
      expect(payload.html, contains('<li>☑ <s>Ekmek</s></li>'));
    });

    test('escapes HTML-significant characters', () {
      final payload = CanvasClipboard.buildPayload(
        texts: [buildText(text: '<b>&')],
        checklists: const [],
      );
      expect(payload.html, contains('&lt;b&gt;&amp;'));
      expect(payload.html, isNot(contains('<b>&')));
    });

    test('turns newlines into line breaks and applies bold', () {
      final payload = CanvasClipboard.buildPayload(
        texts: [buildText(text: 'bir\niki', isBold: true)],
        checklists: const [],
      );
      expect(payload.html, contains('<b>bir<br>iki</b>'));
    });
  });

  group('richTextHtml', () {
    test('uses the base color for text outside every range', () {
      final html = CanvasClipboard.richTextHtml('abc', 0xFF00FF00, const []);
      expect(html, '<span style="color:#00ff00">abc</span>');
    });
  });

  group('sliceRanges', () {
    test('keeps only the overlap and shifts it to the selection start', () {
      final ranges = [
        TextColorRange(start: 3, end: 8, colorValue: 0xFFFF0000),
        TextColorRange(start: 12, end: 15, colorValue: 0xFF0000FF),
      ];
      final sliced = CanvasClipboard.sliceRanges(ranges, 5, 10);

      expect(sliced, hasLength(1));
      expect(sliced.single.start, 0);
      expect(sliced.single.end, 3);
      expect(sliced.single.colorValue, 0xFFFF0000);
    });
  });

  group('buildSelectionPayload', () {
    test('uses the selected text as plain text and colors as html', () {
      final payload = CanvasClipboard.buildSelectionPayload(
        selectedText: 'Dünya',
        colorValue: 0xFF000000,
        ranges: [TextColorRange(start: 0, end: 5, colorValue: 0xFFFF0000)],
      );
      expect(payload.plainText, 'Dünya');
      expect(
        payload.html,
        '<div><span style="color:#ff0000">Dünya</span></div>',
      );
    });
  });
}
