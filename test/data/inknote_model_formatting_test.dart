import 'package:flutter_test/flutter_test.dart';
import 'package:inkflow/data/models/inknote_model.dart';

void main() {
  group('TextData.isItalic', () {
    test('toJson/fromJson round-trip', () {
      final t = TextData(
        id: 't1',
        text: 'merhaba',
        x: 0,
        y: 0,
        colorValue: 0xFF000000,
        fontSize: 16.0,
        isBold: true,
        isItalic: true,
      );
      final decoded = TextData.fromJson(t.toJson());
      expect(decoded.isItalic, isTrue);
      expect(decoded.isBold, isTrue);
      expect(decoded.fontSize, 16.0);
    });

    test('eski not (isItalic alanı olmayan JSON) false olarak açılır', () {
      final legacyJson = {
        'id': 't1',
        'text': 'eski not',
        'x': 0.0,
        'y': 0.0,
        'width': 220.0,
        'height': 0.0,
        'colorValue': 0xFF000000,
        'fontSize': 12.0,
        'isBold': false,
        // isItalic kasıtlı olarak yok.
        'colorRanges': [],
      };
      final decoded = TextData.fromJson(legacyJson);
      expect(decoded.isItalic, isFalse);
    });
  });

  group('ChecklistData.isBulletList', () {
    test('toJson/fromJson round-trip', () {
      final c = ChecklistData(
        id: 'c1',
        x: 0,
        y: 0,
        isBulletList: true,
        rows: [ChecklistRow(id: 'r1', text: 'madde')],
      );
      final decoded = ChecklistData.fromJson(c.toJson());
      expect(decoded.isBulletList, isTrue);
      expect(decoded.rows.single.text, 'madde');
    });

    test('eski not (isBulletList alanı olmayan JSON) false olarak açılır', () {
      final legacyJson = {
        'id': 'c1',
        'x': 0.0,
        'y': 0.0,
        'width': 260.0,
        'colorValue': 0xFF000000,
        'rows': <Map<String, dynamic>>[],
        // isBulletList kasıtlı olarak yok.
      };
      final decoded = ChecklistData.fromJson(legacyJson);
      expect(decoded.isBulletList, isFalse);
    });
  });
}
